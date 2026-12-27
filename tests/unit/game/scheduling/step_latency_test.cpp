#include "pch.hpp"

#include <boost/ut.hpp>

#include "game/scheduling/step_latency.hpp"

using namespace boost::ut;

suite<"step latency"> stepLatencySuite = [] {
	test("percentiles of the steps since the last call") = [] {
		StepLatency::take();
		for (int64_t ms = 1; ms <= 100; ++ms) {
			StepLatency::add(ms * 1000);
		}
		const auto summary = StepLatency::take();
		expect(summary.steps == 100_ul);
		expect(std::abs(summary.p50Ms - 51.0) < 1.1);
		expect(std::abs(summary.p95Ms - 95.0) < 1.1);
		expect(summary.maxMs == 100.0_d);
		expect(StepLatency::take().steps == 0_ul);
	};

	test("a step counts from the packet, or from when the character may move") = [] {
		StepLatency::take();
		PendingStep step;
		step.requested(StepLatency::nowUs() - 40000, -500); // arrived 40 ms ago, the character stood still for longer
		step.sent(0);
		const auto late = StepLatency::take();
		expect(late.steps == 1_ul);
		expect(late.maxMs >= 40.0 and late.maxMs < 400.0);

		step.requested(StepLatency::nowUs() - 5000000, -40); // could only move 40 ms ago: the wait before that is the walk
		step.sent(0);
		const auto waited = StepLatency::take();
		expect(waited.maxMs >= 39.0 and waited.maxMs < 400.0);

		step.requested(StepLatency::nowUs() - 40000, 200); // still 200 ms to wait: not late at all
		step.sent(0);
		expect(StepLatency::take().maxMs == 0.0_d);
	};

	test("only steps that were asked for count") = [] {
		StepLatency::take();
		PendingStep step;
		step.sent(0); // pushed by somebody
		step.requested(StepLatency::nowUs(), 0);
		step.cancelled();
		step.sent(0);
		step.requested(StepLatency::nowUs() - 6000000, -9000); // stood in front of a wall, walked much later
		step.sent(0);
		expect(StepLatency::take().steps == 0_ul);
	};

	test("the next step of a long walk is due by itself") = [] {
		StepLatency::take();
		PendingStep step;
		step.requested(StepLatency::nowUs(), 0);
		step.sent(300);
		step.sent(0);
		step.sent(0);
		expect(StepLatency::take().steps == 2_ul);
	};
};
