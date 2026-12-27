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
#include "game/scheduling/step_latency.hpp"

#include "lib/logging/bot_log.hpp"
#include "lib/thread/thread_pool.hpp"
#include "lib/di/container.hpp"
#include "utils/tools.hpp"

#include "database/database.hpp" // FORK(bot) O5t: DbDispatcherStats

#include <atomic>
#include <chrono>
#include <cstdlib>
#include <thread>

// ============================================================================================
// FORK(bot) O5t: bot-server dispatcher telemetry. PORT(crystal): re-instrumented on Crystal's
// loop (merge -> executeEvents -> executeScheduledEvents; no WDRR lanes, no lane telemetry). Always
// on for the slow-path warnings and gated by BOT_PERF_TELEMETRY=1 for the per-API rates.
//
//   [CYCLE_SLOW]  one dispatcher pass > 10 ms: total, exec (executeEvents), sched
//                 (executeScheduledEvents), merge, gap since the previous pass, tasks
//                 run, the worst task, sync-DB time drained from DbDispatcherStats, asyncWait time
//   [CYCLE_GAP]   > 400 ms between two passes, with the intended wait and the last task's name
//   [DISP_SLOW]   one serial task > 20 ms (kind=serial|scheduled|cycle)
//   [ASYNC_WAIT]  one asyncWait fork-join > 100 ms
//   [DISP_RATES]  per-API enqueue rates every 30 s (BOT_PERF_TELEMETRY=1 only)
//   [DISP_BUSY]   every 60 s: share of the time this thread spent in passes, passes, the longest pass
//   [STEP_LAT]    with it, when a real player walked: how late their steps were answered (step_latency.hpp)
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

	// How busy the dispatcher thread is. Microseconds: most passes are far below one millisecond.
	class BusyMeter {
	public:
		void pass(int64_t beginUs, int64_t endUs) {
			const int64_t us = endUs - beginUs;
			m_busyUs += us;
			m_longestUs = std::max(m_longestUs, us);
			m_passes++;
			if (m_windowBeginUs == 0) {
				m_windowBeginUs = beginUs;
			} else if (endUs - m_windowBeginUs >= WINDOW_US) {
				report(endUs);
			}
		}

	private:
		static constexpr int64_t WINDOW_US = 60000000;

		void report(int64_t nowUs) {
			const auto windowUs = static_cast<double>(nowUs - m_windowBeginUs);
			botlog::debug("[DISP_BUSY] window={:.1f}s busy={:.2f}% passes={} longest={:.1f}ms", windowUs / 1e6, 100.0 * static_cast<double>(m_busyUs) / windowUs, m_passes, static_cast<double>(m_longestUs) / 1000.0);
			if (const auto steps = StepLatency::take(); steps.steps > 0) {
				botlog::debug("[STEP_LAT] window={:.1f}s steps={} p50={:.1f}ms p95={:.1f}ms max={:.1f}ms", windowUs / 1e6, steps.steps, steps.p50Ms, steps.p95Ms, steps.maxMs);
			}
			m_windowBeginUs = nowUs;
			m_busyUs = 0;
			m_longestUs = 0;
			m_passes = 0;
		}

		int64_t m_windowBeginUs = 0;
		int64_t m_busyUs = 0;
		int64_t m_longestUs = 0;
		uint64_t m_passes = 0;
	};

	void observeBotTask(std::string_view context, const char* kind, int64_t durationMs) {
		s_cycleTaskCount++;
		if (durationMs > s_cycleMaxTaskMs) {
			s_cycleMaxTaskMs = durationMs;
			s_cycleMaxTaskCtx.assign(context);
		}
		if (durationMs > 20) {
			botlog::slow(durationMs, "[DISP_SLOW] kind={} name={} duration={}ms", kind, context, durationMs);
		}
	}
}

bool Dispatcher::isOnDispatcherThread() {
	return std::this_thread::get_id() == s_dispatcherThreadId.load(std::memory_order_relaxed);
}

thread_local DispatcherContext Dispatcher::dispacherContext;

Dispatcher &Dispatcher::getInstance() {
	return inject<Dispatcher>();
}

void Dispatcher::init() {
	threadPool.detach_task([this] {
		// FORK(bot) O5t: captured for isOnDispatcherThread().
		s_dispatcherThreadId.store(std::this_thread::get_id(), std::memory_order_relaxed);

		// FORK(bot) O5t state (see the telemetry block above).
		int64_t prevPassEnd = monoMs();
		int64_t lastIntendedWaitMs = 0;
		int64_t lastPerfFlushMs = prevPassEnd;
		BusyMeter busyMeter;

		while (!threadPool.isStopped() && !shuttingDown.load(std::memory_order_acquire)) {
			UPDATE_OTSYS_TIME();

			// FORK(bot) O5t: [DISP_RATES], once per 30 s, BOT_PERF_TELEMETRY=1 only.
			if (perfTelemetryEnabled()) {
				const int64_t nowMs = monoMs();
				if (nowMs - lastPerfFlushMs >= 30000) {
					const double secs = static_cast<double>(nowMs - lastPerfFlushMs) / 1000.0;
					const uint64_t adds = s_addEventCount.exchange(0, std::memory_order_relaxed);
					const uint64_t walks = s_addWalkEventCount.exchange(0, std::memory_order_relaxed);
					const uint64_t scheds = s_scheduleEventCount.exchange(0, std::memory_order_relaxed);
					const uint64_t asyncs = s_asyncEventCount.exchange(0, std::memory_order_relaxed);
					const uint64_t stops = s_stopEventCount.exchange(0, std::memory_order_relaxed);
					if (adds + walks + scheds + asyncs + stops > 0) {
						g_logger().info(
							"[DISP_RATES] window={:.1f}s add={}({:.1f}/s) walk={}({:.1f}/s) sched={}({:.1f}/s) async={}({:.1f}/s) stop={}({:.1f}/s)",
							secs, adds, adds / secs, walks, walks / secs, scheds, scheds / secs, asyncs, asyncs / secs, stops, stops / secs
						);
					}
					lastPerfFlushMs = nowMs;
				}
			}

			// FORK(bot) O5t: per-pass accounting, filled by the task loops / asyncWait.
			const int64_t passBeginUs = StepLatency::nowUs();
			const int64_t passT0 = monoMs();
			const int64_t betweenPasses = passT0 - prevPassEnd;
			s_cycleTaskCount = 0;
			s_cycleMaxTaskMs = 0;
			s_cycleMaxTaskCtx.assign("none");
			s_cycleAsyncWaitMs = 0;

			mergeEvents();
			const int64_t passT1 = monoMs();
			executeEvents();
			const int64_t passT2 = monoMs();
			executeScheduledEvents();
			const int64_t passT3 = monoMs();
			prevPassEnd = passT3;
			busyMeter.pass(passBeginUs, StepLatency::nowUs());

			// FORK(bot) O5t: [CYCLE_SLOW] / [CYCLE_GAP]. The sync-DB counter is drained every pass,
			// logged or not, so the next pass starts from zero.
			const int64_t passTotal = passT3 - passT0;
			const int64_t passDbSyncMs = DbDispatcherStats::fetchResetSyncDbUs() / 1000;
			if (passTotal > 10) {
				botlog::slow(passTotal, "[CYCLE_SLOW] total={}ms exec={}ms sched={}ms merge={}ms gap={}ms tasks={} max={}ms:{} dbsync={}ms await={}ms",
					passTotal, (passT2 - passT1), (passT3 - passT2), (passT1 - passT0),
					betweenPasses, s_cycleTaskCount, s_cycleMaxTaskMs, s_cycleMaxTaskCtx,
					passDbSyncMs, s_cycleAsyncWaitMs);
			}
			// > 400 ms between passes: the dispatcher thread slept too long. Compare `between`
			// (actual) with `intended` (what wait_for was asked): actual >> intended means the
			// wait overshot; a large intended means the scheduled-task head was wrong.
			if (betweenPasses > 400) {
				botlog::slow(betweenPasses, "[CYCLE_GAP] between={}ms intended={}ms last_task={}",
					betweenPasses, lastIntendedWaitMs, s_lastDispTaskCtx);
			}

			// FORK(bot): the check and the wait under one lock. Without it a task that another thread added in
			// between did not wake the dispatcher, and with nothing scheduled the wait never ended: the server
			// hung while starting.
			std::unique_lock lock(signalMutex);
			if (!hasPendingTasks && !shuttingDown.load(std::memory_order_acquire)) {
				const auto intended = timeUntilNextScheduledTask();
				lastIntendedWaitMs = intended.count() > 60000 ? 60000 : intended.count();
				signalSchedule.wait_for(lock, intended);
			} else {
				lastIntendedWaitMs = 0;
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
		// FORK(bot) O5t: name + time every serial task ([DISP_SLOW], CYCLE_SLOW tasks/max,
		// CYCLE_GAP last_task). Serial groups only ever run on the dispatcher thread.
		s_lastDispTaskCtx.assign(task.getContext());
		const int64_t botTaskStart = monoMs();
		if (task.execute()) {
			++dispatcherCycle;
		}
		observeBotTask(task.getContext(), "serial", monoMs() - botTaskStart);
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

	// FORK(bot) O5t: time the fork-join (local partition + retFuture.wait on the pool workers).
	// Accumulated into CYCLE_SLOW await=; big barriers also log on their own.
	const bool awTimed = isOnDispatcherThread();
	const int64_t awStart = awTimed ? monoMs() : 0;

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

	if (awTimed) {
		const int64_t awWall = monoMs() - awStart;
		s_cycleAsyncWaitMs += awWall;
		if (awWall > 100) {
			g_logger().warn("[ASYNC_WAIT] n={} wall={}ms", requestSize, awWall);
		}
	}
}


void Dispatcher::executeInlineAsyncEvents(const uint8_t groupId) {
	auto &tasks = m_tasks[groupId];
	if (tasks.empty()) {
		return;
	}

	// FORK(bot) PORT(crystal) #160: asyncWait's single-partition path, i.e. the same async context
	// and the same nested-asyncWait guard, without the fork-join across the pool.
	const bool wasDisabled = asyncWaitDisabled;
	asyncWaitDisabled = true;
	for (auto &task : tasks) {
		dispacherContext.type = DispatcherType::AsyncEvent;
		dispacherContext.group = static_cast<TaskGroup>(groupId);
		dispacherContext.taskName = task.getContext();
		task.execute();
		dispacherContext.reset();
	}
	asyncWaitDisabled = wasDisabled;

	tasks.clear();
}

void Dispatcher::executeEvents(const TaskGroup startGroup) {
	for (uint_fast8_t groupId = static_cast<uint8_t>(startGroup); groupId < static_cast<uint8_t>(TaskGroup::Last); ++groupId) {
		if (groupId == static_cast<uint8_t>(TaskGroup::Serial) || groupId == static_cast<uint8_t>(TaskGroup::Walk)) {
			executeSerialEvents(groupId);
		} else if (groupId == static_cast<uint8_t>(TaskGroup::WalkBackground)) {
			executeInlineAsyncEvents(groupId);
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

		// FORK(bot): Game::shutdown() flips shuttingDown as a task of this same pass. The loop only
		// re-checks the flag between passes, so without this guard the rest of the pass would still
		// run promoted scheduled/cycle tasks while Game::shutdown destroys what they capture.
		if (shuttingDown.load(std::memory_order_acquire)) {
			scheduledTasksRef.erase(task->getId());
			++it;
			continue;
		}

		dispacherContext.type = task->isCycle() ? DispatcherType::CycleEvent : DispatcherType::ScheduledEvent;
		dispacherContext.group = TaskGroup::Serial;
		dispacherContext.taskName = task->getContext();

		s_lastDispTaskCtx.assign(task->getContext()); // FORK(bot) O5t
		const int64_t botTaskStart = monoMs();
		const bool executed = task->execute();
		observeBotTask(task->getContext(), task->isCycle() ? "cycle" : "scheduled", monoMs() - botTaskStart);
		if (executed && task->isCycle()) {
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
	// FORK(bot): before the merge, so that a task added during it sets this again.
	hasPendingTasks = false;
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
	s_addEventCount.fetch_add(1, std::memory_order_relaxed); // FORK(bot) O5t [DISP_RATES] add=
	const auto &thread = getThreadTask();
	std::scoped_lock lock(thread->mutex);
	thread->tasks[static_cast<uint8_t>(TaskGroup::Serial)].emplace_back(expiresAfterMs, std::move(f), context);
	notify();
}

void Dispatcher::addWalkEvent(std::function<void(void)> &&f, uint32_t expiresAfterMs) {
	s_addWalkEventCount.fetch_add(1, std::memory_order_relaxed); // FORK(bot) O5t [DISP_RATES] walk=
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
	s_scheduleEventCount.fetch_add(1, std::memory_order_relaxed); // FORK(bot) O5t [DISP_RATES] sched=
	const auto &thread = getThreadTask();
	std::scoped_lock lock(thread->mutex);

	auto eventId = scheduledTasksRef
					   .emplace(task->getId(), thread->scheduledTasks.emplace_back(task))
					   .first->first;

	notify();
	return eventId;
}

void Dispatcher::asyncEvent(std::function<void(void)> &&f, TaskGroup group) {
	s_asyncEventCount.fetch_add(1, std::memory_order_relaxed); // FORK(bot) O5t [DISP_RATES] async=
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
	s_stopEventCount.fetch_add(1, std::memory_order_relaxed); // FORK(bot) O5t [DISP_RATES] stop=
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
