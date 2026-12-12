////////////////////////////////////////////////////////////////////////
// Crystal Server - an opensource roleplaying game
////////////////////////////////////////////////////////////////////////
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
////////////////////////////////////////////////////////////////////////

#include "game/scheduling/dispatcher.hpp"

#include "lib/thread/thread_pool.hpp"
#include "lib/di/container.hpp"
#include "utils/tools.hpp"

#include "database/database.hpp" // FORK(bot) O5t: DbDispatcherStats

#include <atomic>
#include <chrono>
#include <cstdlib>
#include <thread>

thread_local DispatcherContext Dispatcher::dispacherContext;

Dispatcher &Dispatcher::getInstance() {
	return inject<Dispatcher>();
}

void Dispatcher::init() {
	threadPool.detach_task([this] {
		std::unique_lock asyncLock(dummyMutex);

		while (!threadPool.isStopped()) {
			UPDATE_OTSYS_TIME();

			mergeEvents();
			executeEvents();
			executeScheduledEvents();

			if (!hasPendingTasks) {
				signalSchedule.wait_for(asyncLock, timeUntilNextScheduledTask());
			}
		}
	});
}

void Dispatcher::executeSerialEvents(const uint8_t groupId) {
	auto &tasks = m_tasks[groupId];
	if (tasks.empty()) {
		return;
	}

	dispacherContext.group = static_cast<TaskGroup>(groupId);
	dispacherContext.type = DispatcherType::Event;

	for (const auto &task : tasks) {
		dispacherContext.taskName = task.getContext();
		if (task.execute()) {
			++dispatcherCycle;
		}
	}
	tasks.clear();

	dispacherContext.reset();
}

void Dispatcher::executeParallelEvents(const uint8_t groupId) {
	auto &tasks = m_tasks[groupId];
	if (tasks.empty()) {
		return;
	}

	asyncWait(tasks.size(), [groupId, &tasks](size_t i) {
		dispacherContext.type = DispatcherType::AsyncEvent;
		dispacherContext.group = static_cast<TaskGroup>(groupId);
		dispacherContext.taskName = tasks[i].getContext();
		tasks[i].execute();

		dispacherContext.reset();
	});

	tasks.clear();
}

void Dispatcher::asyncWait(size_t requestSize, std::function<void(size_t i)> &&f) {
	if (requestSize == 0) {
		return;
	}

	// This prevents an async call from running inside another async call.
	if (asyncWaitDisabled) {
		for (uint_fast64_t i = 0; i < requestSize; ++i) {
			f(i);
		}
		return;
	}

	const auto &partitions = generatePartition(requestSize);
	const auto pSize = partitions.size();

	BS::multi_future<void> retFuture;

	if (pSize > 1) {
		asyncWaitDisabled = true;
		const auto min = partitions[1].first;
		const auto max = partitions[partitions.size() - 1].second;
		retFuture = threadPool.submit_loop(min, max, [&f](const unsigned int i) { f(i); });
	}

	const auto &[min, max] = partitions[0];
	for (uint_fast64_t i = min; i < max; ++i) {
		f(i);
	}

	if (pSize > 1) {
		retFuture.wait();
		asyncWaitDisabled = false;
	}
}

// ============================================================================================
// FORK(bot) O5t: bot-server dispatcher telemetry, re-instrumented on upstream's lane loop
// (#4023/#4030/#4036). It sits ALONGSIDE upstream's lane telemetry (queue latency, lane
// runtime, adaptive budgets; logged by logRuntimeTelemetry when dispatcher telemetry is on):
// both lenses are kept on purpose (user directive, July). Ours is always on for the slow-path
// warnings and gated by BOT_PERF_TELEMETRY=1 for the per-API rates.
//
//   [CYCLE_SLOW]  one dispatcher pass > 10 ms: total, exec (executeReadyEvents), sched
//                 (promoteScheduledEvents + budgets), merge, gap since the previous pass, tasks
//                 run, the worst task, sync-DB time drained from DbDispatcherStats, asyncWait time
//   [CYCLE_GAP]   > 400 ms between two passes, with the intended wait and the last task's name
//   [DISP_SLOW]   one serial task > 20 ms (kind=serial|scheduled|cycle)
//   [ASYNC_WAIT]  one asyncWait fork-join > 100 ms
//   [DISP_RATES]  per-API enqueue rates every 30 s (BOT_PERF_TELEMETRY=1 only)
//
// Field names are what the perf collector and the test harness parse.
// All durations use a real monotonic clock: OTSYS_TIME() is cached once per pass, so anything
// measured with it inside a pass reads 0 (JITTER FIX 2026-06-10).
// ============================================================================================
namespace {
	std::atomic<std::thread::id> s_dispatcherThreadId {};

	bool perfTelemetryEnabled() {
		static const bool enabled = []() {
			const char* v = std::getenv("BOT_PERF_TELEMETRY");
			return v != nullptr && v[0] == '1';
		}();
		return enabled;
	}

	std::atomic<uint64_t> s_addEventCount { 0 };
	std::atomic<uint64_t> s_addWalkEventCount { 0 };
	std::atomic<uint64_t> s_scheduleEventCount { 0 };
	std::atomic<uint64_t> s_asyncEventCount { 0 };
	std::atomic<uint64_t> s_stopEventCount { 0 };

	inline int64_t monoMs() {
		return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
	}

	// Dispatcher-thread only (executeTask checks isOnDispatcherThread(): parallel lanes run it on workers too).
	std::string s_lastDispTaskCtx = "none";
	uint32_t s_cycleTaskCount = 0;
	int64_t s_cycleMaxTaskMs = 0;
	std::string s_cycleMaxTaskCtx = "none";
	int64_t s_cycleAsyncWaitMs = 0;

	void observeBotTask(std::string_view context, const char* kind, int64_t durationMs) {
		s_cycleTaskCount++;
		if (durationMs > s_cycleMaxTaskMs) {
			s_cycleMaxTaskMs = durationMs;
			s_cycleMaxTaskCtx.assign(context);
		}
		if (durationMs > 20) {
			g_logger().warn("[DISP_SLOW] kind={} name={} duration={}ms", kind, context, durationMs);
		}
	}
}

bool Dispatcher::isOnDispatcherThread() {
	return std::this_thread::get_id() == s_dispatcherThreadId.load(std::memory_order_relaxed);
}

void Dispatcher::executeEvents(const TaskGroup startGroup) {
	for (uint_fast8_t groupId = static_cast<uint8_t>(startGroup); groupId < static_cast<uint8_t>(TaskGroup::Last); ++groupId) {
		if (groupId == static_cast<uint8_t>(TaskGroup::Serial) || groupId == static_cast<uint8_t>(TaskGroup::Walk)) {
			executeSerialEvents(groupId);
		} else {
			executeParallelEvents(groupId);
		}
	}
}

void Dispatcher::executeScheduledEvents() {
	auto &threadScheduledTasks = getThreadTask()->scheduledTasks;

	auto it = scheduledTasks.begin();
	while (it != scheduledTasks.end()) {
		const auto &task = *it;
		if (task->getTime() > OTSYS_TIME()) {
			break;
		}

		dispacherContext.type = task->isCycle() ? DispatcherType::CycleEvent : DispatcherType::ScheduledEvent;
		dispacherContext.group = TaskGroup::Serial;
		dispacherContext.taskName = task->getContext();

		if (task->execute() && task->isCycle()) {
			task->updateTime();
			threadScheduledTasks.emplace_back(task);
		} else {
			scheduledTasksRef.erase(task->getId());
		}

		++it;
	}

	if (it != scheduledTasks.begin()) {
		scheduledTasks.erase(scheduledTasks.begin(), it);
	}

	dispacherContext.reset();
}

void Dispatcher::__mergeEvents() {
	for (const auto &thread : threads) {
		std::scoped_lock lock(thread->mutex);
		for (uint8_t group = 0; group < static_cast<uint8_t>(TaskGroup::Last); ++group) {
			auto &threadTasks = thread->tasks[group];
			auto &tasks = m_tasks[group];

			if (threadTasks.empty()) {
				continue;
			}

			if (threadTasks.size() > tasks.size()) {
				tasks.swap(threadTasks);
			}

			if (!threadTasks.empty()) {
				tasks.insert(tasks.end(), make_move_iterator(threadTasks.begin()), make_move_iterator(threadTasks.end()));
				threadTasks.clear();
			}
		}

		if (!thread->scheduledTasks.empty()) {
			scheduledTasks.insert(make_move_iterator(thread->scheduledTasks.begin()), make_move_iterator(thread->scheduledTasks.end()));
			thread->scheduledTasks.clear();
		}
	}
	checkPendingTasks();
}

// Merge only async thread events with main dispatch events
void Dispatcher::mergeAsyncEvents() {
	__mergeEvents();
}

// Merge thread events with main dispatch events
void Dispatcher::mergeEvents() {
	__mergeEvents();
}

std::chrono::milliseconds Dispatcher::timeUntilNextScheduledTask() const {
	constexpr auto CHRONO_0 = std::chrono::milliseconds(0);
	constexpr auto CHRONO_MILI_MAX = std::chrono::milliseconds::max();

	if (scheduledTasks.empty()) {
		return CHRONO_MILI_MAX;
	}

	const auto &task = *scheduledTasks.begin();
	const auto timeRemaining = std::chrono::milliseconds(task->getTime() - OTSYS_TIME());
	return std::max<std::chrono::milliseconds>(timeRemaining, CHRONO_0);
}

void Dispatcher::addEvent(std::function<void(void)> &&f, std::string_view context, uint32_t expiresAfterMs) {
	const auto &thread = getThreadTask();
	std::scoped_lock lock(thread->mutex);
	thread->tasks[static_cast<uint8_t>(TaskGroup::Serial)].emplace_back(expiresAfterMs, std::move(f), context);
	notify();
}

void Dispatcher::addWalkEvent(std::function<void(void)> &&f, uint32_t expiresAfterMs) {
	const auto &thread = getThreadTask();
	std::scoped_lock lock(thread->mutex);
	auto context = this->context().taskName;
	if (context.empty()) {
		context = "Game::walkEvent";
	}
	thread->tasks[static_cast<uint8_t>(TaskGroup::Walk)].emplace_back(expiresAfterMs, std::move(f), context);
	notify();
}

uint64_t Dispatcher::scheduleEvent(const std::shared_ptr<Task> &task) {
	const auto &thread = getThreadTask();
	std::scoped_lock lock(thread->mutex);

	auto eventId = scheduledTasksRef
					   .emplace(task->getId(), thread->scheduledTasks.emplace_back(task))
					   .first->first;

	notify();
	return eventId;
}

void Dispatcher::asyncEvent(std::function<void(void)> &&f, TaskGroup group) {
	const auto &thread = getThreadTask();
	std::scoped_lock lock(thread->mutex);
	auto context = dispacherContext.taskName;
	if (context.empty()) {
		context = "Dispatcher::asyncEvent";
	}
	thread->tasks[static_cast<uint8_t>(group)].emplace_back(0, std::move(f), context);
	notify();
}

void Dispatcher::stopEvent(uint64_t eventId) {
	auto it = scheduledTasksRef.find(eventId);
	if (it != scheduledTasksRef.end()) {
		it->second->cancel();
		scheduledTasksRef.erase(it);
	}
}

void Dispatcher::safeCall(std::function<void(void)> &&f) {
	if (dispacherContext.isAsync()) {
		addEvent(std::move(f), dispacherContext.taskName);
	} else {
		f();
	}
}

bool DispatcherContext::isOn() {
	return OTSYS_TIME() != 0;
}
	observeBot();
