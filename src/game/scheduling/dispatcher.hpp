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

#pragma once

#include "task.hpp"
#include "lib/thread/thread_pool.hpp"

static constexpr uint16_t DISPATCHER_TASK_EXPIRATION = 2000;
static constexpr uint16_t SCHEDULER_MINTICKS = 50;
static constexpr uint16_t NPC_SELL_TICKS = 150;

enum class TaskGroup : int8_t {
	ThreadPool = -1,
	Walk,
	WalkParallel,
	// FORK(bot) PORT(crystal) #160: creature async batches of monsters no real player (and no
	// cast-watched bot) can see. Run inline on the dispatcher thread, still in the async context:
	// forking these small, frequent batches woke every pool worker for almost no work.
	WalkBackground,
	Serial,
	GenericParallel,
	Last
};

enum class DispatcherType : uint8_t {
	None,
	Event,
	AsyncEvent,
	ScheduledEvent,
	CycleEvent
};

struct DispatcherContext {
	static bool isOn();

	bool isGroup(const TaskGroup _group) const {
		return group == _group;
	}

	bool isAsync() const {
		return type == DispatcherType::AsyncEvent;
	}

	auto getGroup() const {
		return group;
	}

	auto getName() const {
		return taskName;
	}

	auto getType() const {
		return type;
	}

private:
	void reset() {
		group = TaskGroup::ThreadPool;
		type = DispatcherType::None;
		taskName = "ThreadPool::call";
	}

	DispatcherType type = DispatcherType::None;
	TaskGroup group = TaskGroup::ThreadPool;
	std::string_view taskName;

	friend class Dispatcher;
};

// FORK(bot): forward declaration so Dispatcher can friend Game without including game.hpp
// (game.hpp transitively pulls dispatcher.hpp via many paths).
class Game;

/**
 * Dispatcher allow you to dispatch a task async to be executed
 * in the dispatching thread. You can dispatch with an expiration
 * time, after which the task will be ignored.
 */
class Dispatcher {
public:
	explicit Dispatcher(ThreadPool &threadPool) :
		threadPool(threadPool) {
		// FORK(bot) INVARIANT: one ThreadTask slot for EVERY thread that ever enqueues
		// (addEvent/addWalkEvent/scheduleEvent/...). ThreadPool::getThreadId() hands out
		// global sequential ids to ANY first-calling thread and getThreadTask() indexes this
		// vector with it unchecked. Upstream's "+1" covers the pool threads + the main/asio
		// thread; our dedicated BotDatabaseTasks worker needs one more (HOTFIX 2026-06-11:
		// it claimed pool_count+1 -> threads[OOB] -> SIGSEGV ~2 min into every boot). "+4" =
		// main/asio + BotDatabaseTasks + 2 headroom. NOTE (15.25): MonsterComputeService's
		// "canary-ai" workers are dedicated threads too; with monsterComputeThreads > 0 any of
		// them that enqueued directly would need a slot as well.
		threads.reserve(threadPool.get_thread_count() + 4);
		for (uint_fast16_t i = 0; i < threads.capacity(); ++i) {
			threads.emplace_back(std::make_unique<ThreadTask>());
		}

		scheduledTasksRef.reserve(2000);
	}

	// Ensures that we don't accidentally copy it
	Dispatcher(const Dispatcher &) = delete;
	Dispatcher operator=(const Dispatcher &) = delete;

	static Dispatcher &getInstance();

	void addEvent(std::function<void(void)> &&f, std::string_view context, uint32_t expiresAfterMs = 0);
	void addWalkEvent(std::function<void(void)> &&f, uint32_t expiresAfterMs = 0); // No need context name

	uint64_t cycleEvent(uint32_t delay, std::function<void(void)> &&f, std::string_view context) {
		return scheduleEvent(delay, std::move(f), context, true);
	}

	uint64_t scheduleEvent(const std::shared_ptr<Task> &task);
	uint64_t scheduleEvent(uint32_t delay, std::function<void(void)> &&f, std::string_view context) {
		return scheduleEvent(delay, std::move(f), context, false);
	}

	void asyncEvent(std::function<void(void)> &&f, TaskGroup group = TaskGroup::GenericParallel);
	void asyncWait(size_t size, std::function<void(size_t i)> &&f);

	uint64_t asyncCycleEvent(uint32_t delay, std::function<void(void)> &&f, TaskGroup group = TaskGroup::GenericParallel) {
		return scheduleEvent(
			delay, [this, f = std::move(f), group] { asyncEvent([f] { f(); }, group); }, dispacherContext.taskName, true, false
		);
	}

	uint64_t asyncScheduleEvent(uint32_t delay, std::function<void(void)> &&f, TaskGroup group = TaskGroup::GenericParallel) {
		return scheduleEvent(
			delay, [this, f = std::move(f), group] { asyncEvent([f] { f(); }, group); }, dispacherContext.taskName, false, false
		);
	}

	/**
	 * @brief Executes an action wrapped in a std::function safely on the dispatcher thread.
	 *
	 * This method ensures that the given function is executed on the correct thread (the dispatcher thread).
	 * If this method is called from a different thread, it will redirect execution to the dispatcher thread,
	 * using appropriate mechanisms (such as message queues or event loops).
	 * If called directly from the dispatcher thread, it will execute the function immediately.
	 *
	 * @param action The function wrapped in a std::function<void(void)> that should be executed.
	 *
	 * @note This method is useful in multi-threaded applications to avoid race conditions or thread context violations.
	 */
	void safeCall(std::function<void(void)> &&f);

	[[nodiscard]] uint64_t getDispatcherCycle() const {
		return dispatcherCycle;
	}

	void stopEvent(uint64_t eventId);

	const auto &context() const {
		return dispacherContext;
	}

	[[nodiscard]] bool isShuttingDown() const noexcept {
		return shuttingDown.load(std::memory_order_acquire);
	}

	// FORK(bot) O5t: true when called from the dispatcher loop thread. database.cpp uses it to
	// time synchronous MariaDB queries that run on the dispatcher (they block every lane).
	// Compares std::this_thread::get_id() with the id captured in init(); free to call.
	[[nodiscard]] static bool isOnDispatcherThread();

private:
	thread_local static DispatcherContext dispacherContext;

	const auto &getThreadTask() const {
		return threads[ThreadPool::getThreadId()];
	}

	uint64_t scheduleEvent(uint32_t delay, std::function<void(void)> &&f, std::string_view context, bool cycle, bool log = true) {
		return scheduleEvent(std::make_shared<Task>(std::move(f), context, delay, cycle, log));
	}

	void init();
	void shutdown() {
		// FORK(bot) PORT(crystal): canary's dispatcher has a shuttingDown flag (upstream #3527) that
		// Game::shutdown() flips at its START, so no scheduled [this] lambda (spawn checks, ...) runs
		// on the objects Game::shutdown is destroying. Crystal had none; this is the same rule:
		// scheduled/cycle tasks are dropped and the loop stops after the current pass.
		shuttingDown.store(true, std::memory_order_release);
		wake();
	}

	inline void mergeAsyncEvents();
	inline void mergeEvents();
	inline void __mergeEvents();

	inline void executeEvents(const TaskGroup startGroup = TaskGroup::Walk);
	inline void executeScheduledEvents();

	inline void executeSerialEvents(const uint8_t groupId);
	inline void executeParallelEvents(const uint8_t groupId);
	inline void executeInlineAsyncEvents(const uint8_t groupId); // FORK(bot) PORT(crystal) #160
	inline std::chrono::milliseconds timeUntilNextScheduledTask() const;

	inline void checkPendingTasks() {
		for (uint_fast8_t i = 0; i < static_cast<uint8_t>(TaskGroup::Last); ++i) {
			if (!m_tasks[i].empty()) {
				hasPendingTasks = true;
				break;
			}
		}
	}

	void notify() {
		if (!hasPendingTasks && !hasPendingTasks.exchange(true)) {
			wake();
		}
	}

	// FORK(bot): with the lock, the signal cannot fall between the dispatcher's last check and its wait.
	void wake() {
		{ std::scoped_lock lock(signalMutex); }
		signalSchedule.notify_one();
	}

	std::vector<std::pair<uint64_t, uint64_t>> generatePartition(size_t size) const {
		if (size == 0) {
			return {};
		}

		const size_t threadCount = threadPool.get_thread_count();
		std::vector<std::pair<uint64_t, uint64_t>> list;
		list.reserve(threadCount);

		const size_t sizePerBlock = (size + threadCount - 1) / threadCount;
		for (size_t i = 0; i < size; i += sizePerBlock) {
			list.emplace_back(i, std::min<uint64_t>(size, i + sizePerBlock));
		}

		return list;
	}

	uint_fast64_t dispatcherCycle = 0;

	ThreadPool &threadPool;
	std::condition_variable signalSchedule;
	std::atomic_bool hasPendingTasks = false;
	std::atomic_bool shuttingDown = false; // FORK(bot) PORT(crystal), see shutdown()
	std::mutex signalMutex; // FORK(bot): held by the dispatcher from its last check for pending tasks until it waits.

	// Thread Events
	struct ThreadTask {
		ThreadTask() {
			for (auto &task : tasks) {
				task.reserve(2000);
			}
			scheduledTasks.reserve(2000);
		}

		std::array<std::vector<Task>, static_cast<uint8_t>(TaskGroup::Last)> tasks;
		std::vector<std::shared_ptr<Task>> scheduledTasks;
		std::mutex mutex;
	};

	std::vector<std::unique_ptr<ThreadTask>> threads;

	// Main Events
	std::array<std::vector<Task>, static_cast<uint8_t>(TaskGroup::Last)> m_tasks;
	phmap::btree_multiset<std::shared_ptr<Task>, Task::Compare> scheduledTasks {};
	phmap::parallel_flat_hash_map_m<uint64_t, std::shared_ptr<Task>> scheduledTasksRef {};

	bool asyncWaitDisabled = false;

	friend class CrystalServer;
	// FORK(bot): Game::shutdown() calls shutdown() at its START, before map.spawnsMonster.clear()
	// destroys the spawns, so no queued task can run on them (see Game::shutdown).
	friend class Game;
};

constexpr auto g_dispatcher = Dispatcher::getInstance;
