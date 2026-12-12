import { afterEach, describe, expect, it, vi } from "vitest";
import { SwipeDetector } from "@/lib/gesture/swipeDetector";
import { HeadTiltDetector } from "@/lib/gesture/headTiltDetector";
import { createReaderCommandBus } from "@/lib/reader/commandBus";
import { ConfirmedPageNavigator } from "@/lib/reader/confirmedPageNavigation";

afterEach(() => vi.useRealTimers());

const palm = (timestamp: number, x: number) => ({ timestamp, x, y: 0.5, confidence: 0.9, open: true, handPresent: true });
const face = (timestamp: number, rollDegrees: number) => ({ timestamp, rollDegrees, facePresent: true, quality: 0.9 });

describe("responsive gesture contract", () => {
  it("handles 640 repeated or alternating tilts at different thresholds and frame rates", () => {
    for (const fps of [8, 12, 15, 20]) {
      for (const degrees of [3, 8, 12, 25]) {
        const detector = new HeadTiltDetector();
        detector.setTiltDegrees(degrees);
        let frame = 0;
        function push(angle: number) {
          const offset = 4 + .35 * Math.sin(frame * 1.13);
          return detector.push(face(frame++ * 1000 / fps, offset + angle));
        }
        for (let n = 0; n < 12; n++) push(0);
        for (let n = 0; n < 40; n++) {
          const sign = [1, -1, -1, 1][n % 4];
          const angles = [.25, .55, 1, 1, .7, 0, 0];
          const turns = angles.flatMap((fraction, i) => {
            const event = push(sign * fraction * (degrees + 1));
            return event ? [{ frame: i, direction: event.direction }] : [];
          });
          expect(turns, `${degrees}°, ${fps} FPS, tilt ${n}`).toEqual([
            { frame: 3, direction: sign > 0 ? "right" : "left" },
          ]);
        }
      }
    }
  });

  it("turns exactly once on each of 480 alternating and repeated swipes", () => {
    for (const fps of [8, 12, 15, 20]) {
      for (const sensitivity of ["low", "medium", "high"] as const) {
        const detector = new SwipeDetector(sensitivity);
        let index = 0;
        for (let n = 0; n < 40; n++) {
          const sign = [1, -1, -1, 1][n % 4];
          const start = n === 0 ? -.08 : 0;
          const motion = [start, start + .07, start + .15, start + .23, .16, .08, 0, 0];
          const turns = motion.flatMap(x => {
            const jitter = .003 * Math.sin(index * 1.7);
            return detector.push(palm(index++ * 1000 / fps, .5 + sign * x + jitter))?.direction ?? [];
          });
          expect(turns, `${sensitivity}, ${fps} FPS, swipe ${n}`).toEqual([sign > 0 ? "right" : "left"]);
        }
      }
    }
  });

  it("rejects two-frame tracking jumps but follows a gradual larger tilt", () => {
    const head = new HeadTiltDetector();
    const angles = [0, 0, 0, 0, 0, 0, 0, 20, 20, 0, 0, 4, 9, 16];
    const turns = angles.flatMap((roll, i) => head.push(face(i * 60, roll)) ? [i] : []);
    expect(turns).toEqual([13]);
  });
  it("ignores slow recoils across the middle, including off-center starts", () => {
    for (const sign of [-1, 1]) {
      for (const step of [.01, .015, .02, .025, .035, .06]) {
        const detector = new SwipeDetector();
        const offsets = [-.24, -.16, -.08, 0, .08, .16];
        for (let x = .16 - step; x >= -.24; x -= step) offsets.push(x);
        const turns = offsets.flatMap((x, i) =>
          detector.push(palm(i * 60, .5 + sign * x))?.direction ?? []);
        expect(turns, `step ${step}`).toEqual([sign > 0 ? "right" : "left"]);
      }
    }
  });

  it("rejects single spikes, stale frames and interrupted resets", () => {
    const d = new HeadTiltDetector();
    for (let t = 0; t <= 300; t += 50) d.push(face(t, 0));
    for (const sample of [face(350, 10), face(350, 10), face(400, 0), face(450, 10),
      { ...face(500, 10), quality: 0.1 }, face(550, 0), face(600, 10), face(960, 10)]) {
      expect(d.push(sample)).toBeUndefined();
    }
    expect(d.push(face(1020, 10))?.direction).toBe("right");
    d.push(face(1080, 0));
    d.push(face(1800, 0));
    expect(d.getMetrics().state).toBe("cooldown");
    d.push(face(1860, 0));
    expect(d.getMetrics().state).toBe("ready");
  });

  it.each([8, 12, 15, 20])("keeps ten synthetic minutes of reading quiet at %i FPS", (fps) => {
    const head = new HeadTiltDetector();
    const hand = new SwipeDetector();
    const turns = [];
    for (let i = 0; i < fps * 600; i++) {
      const t = i * 1000 / fps;
      const spike = i % 171 === 54;
      const lost = i % 223 === 19;
      const angle = Math.sin(t / 2800) * 3.7 + Math.cos(t / 300) * .6;
      const tilt = head.push({ ...face(t, spike ? 10 : angle), facePresent: !lost });
      const swipe = hand.push({ ...palm(t, spike ? .72 : .5 + Math.sin(t / 2400) * .045
        + Math.sin(t / 113) * .009), handPresent: !lost });
      if (tilt || swipe) turns.push(t);
    }
    expect(turns).toEqual([]);
  });
  it.each([8, 12, 15, 20])("confirms a brief tilt on the second sample at %i FPS", (fps) => {
    for (const sign of [-1, 1]) {
      const detector = new HeadTiltDetector();
      const tick = 1000 / fps;
      for (let i = 0; i < 12; i++) detector.push(face(i * tick, 3));
      const results = [10, 10, 0, 0, -10, -10, 0].flatMap((angle, i) => {
        const event = detector.push(face((i + 12) * tick, 3 + angle * sign));
        return event ? [[i, event.direction]] : [];
      });
      expect(results).toEqual([[1, sign > 0 ? "right" : "left"], [5, sign > 0 ? "left" : "right"]]);
    }
  });

  it.each([1, -1])("can reset at frame center after an off-center start (%i)", (sign) => {
    for (const sensitivity of ["low", "medium", "high"] as const) {
      const detector = new SwipeDetector(sensitivity);
      const offsets = [-.08, 0, .08, .16, .08, 0, .005, -.08, -.16, -.24];
      const turns = offsets.flatMap((x, i) => detector.push(palm(i * 65, .5 + sign * x))?.direction ?? []);
      expect(turns).toEqual(sign > 0 ? ["right", "left"] : ["left", "right"]);
    }
  });

  it.each([1, -1])("ignores small reverse preparation before a swipe (%i)", (sign) => {
    const detector = new SwipeDetector();
    const turns = [0, -.02, .05, .13].flatMap((x, i) =>
      detector.push(palm(i * 65, .5 + sign * x))?.direction ?? []);
    expect(turns).toEqual([sign > 0 ? "right" : "left"]);
  });

  it("never rearms on a held endpoint or a continuous return through screen center", () => {
    for (const sign of [-1, 1]) {
      const detector = new SwipeDetector();
      const offsets = [-.24, -.16, -.08, 0, 0, 0, .10, .16, .09, .04, 0, -.05, -.12, -.20, -.24];
      const turns = offsets.flatMap((x, i) => detector.push(palm(i * 65, .5 + sign * x))?.direction ?? []);
      expect(turns).toEqual([sign > 0 ? "right" : "left"]);
    }
  });

  it.each([1, -1])("recognizes a moving palm without a stationary lock (%s)", (sign) => {
    const detector = new SwipeDetector();
    const detections = [0, 50, 100, 150].flatMap((time, index) => {
      const detection = detector.push(palm(time, 0.5 + sign * index * 0.07));
      return detection ? [detection] : [];
    });
    expect(detections).toEqual([expect.objectContaining({ direction: sign > 0 ? "right" : "left" })]);
  });

  it("ignores the return stroke and accepts a second swipe without waiting", () => {
    const detector = new SwipeDetector();
    const positions = [0.5, 0.57, 0.65, 0.72, 0.62, 0.5, 0.5, 0.57, 0.65];
    const detections = positions.flatMap((x, index) => {
      const detection = detector.push(palm(index * 50, x));
      return detection ? [detection] : [];
    });
    expect(detections.map(({ direction }) => direction)).toEqual(["right", "right"]);
  });

  it("recognizes two brief head tilts separated by neutral, without a timed cooldown", () => {
    const detector = new HeadTiltDetector();
    for (let time = 0; time <= 300; time += 50) detector.push(face(time, 0));
    const samples = [15, 15, 15, 0, 0, 0, 15, 15, 15];
    const detections = samples.flatMap((roll, index) => {
      const detection = detector.push(face(350 + index * 50, roll));
      return detection ? [{ ...detection, at: 350 + index * 50 }] : [];
    });
    expect(detections.map(({ direction }) => direction)).toEqual(["right", "right"]);
    expect(detections[0].at - 350).toBeLessThanOrEqual(200);
    expect(detections[1].at - 650).toBeLessThanOrEqual(200);
  });

  it("honors two commands while the first visible-page confirmation is pending", async () => {
    vi.useFakeTimers();
    let currentPage = 1;
    const requests: number[] = [];
    const navigator = new ConfirmedPageNavigator({
      getCurrentPage: () => currentPage,
      setCurrentPage: (page) => {
        currentPage = page;
        requests.push(page);
        setTimeout(() => navigator.confirm(page), 50);
      },
    });
    const bus = createReaderCommandBus();
    bus.subscribe(() => navigator.navigate(currentPage + 1));
    const first = bus.dispatch({ type: "nextPage", source: "gesture" });
    const second = bus.dispatch({ type: "nextPage", source: "gesture" });
    await vi.advanceTimersByTimeAsync(110);
    expect(await first).toMatchObject({ status: "confirmed", to: 2 });
    expect(await second).toMatchObject({ status: "confirmed", to: 3 });
    expect(requests).toEqual([2, 3]);
  });

  it.each([3, 6, 12, 25])("adjusts head movement to %s degrees without adding a hold", (degrees) => {
    const detector = new HeadTiltDetector();
    detector.setTiltDegrees(degrees);
    for (let time = 0; time <= 300; time += 50) detector.push(face(time, 4));
    const results = [350, 400, 450].flatMap((time) => {
      const result = detector.push(face(time, 4 + degrees + 1));
      return result ? [{ ...result, time }] : [];
    });
    expect(results).toHaveLength(1);
    expect(results[0].time - 350).toBeLessThanOrEqual(200);
    expect(results[0].direction).toBe("right");
  });

  it("keeps the learned head center across interruptions and movement changes", () => {
    const detector = new HeadTiltDetector();
    for (let time = 0; time <= 300; time += 50) detector.push(face(time, 8));
    detector.resetMotion();
    detector.setSensitivity("high");
    detector.setTiltDegrees(5);
    expect(detector.getMetrics().neutralRollDegrees).toBe(8);
    expect(detector.getMetrics().state).not.toBe("calibrating");
    detector.push(face(350, 8));
    detector.push(face(400, 8));
    expect(detector.getMetrics().state).toBe("ready");
    detector.push({ ...face(5000, 0), facePresent: false });
    expect(detector.getMetrics().state).not.toBe("calibrating");
    expect(detector.getMetrics().neutralRollDegrees).toBe(8);
  });

  it("cancels queued work for a closed PDF instead of turning the newly opened PDF", async () => {
    const bus = createReaderCommandBus();
    let finish!: () => void;
    const unsubscribe = bus.subscribe(async () => {
      await new Promise<void>((resolve) => { finish = resolve; });
      return { status: "confirmed", from: 1, to: 2 };
    });
    const first = bus.dispatch({ type: "nextPage", source: "gesture" });
    const second = bus.dispatch({ type: "nextPage", source: "gesture" });
    unsubscribe();
    const newReader = vi.fn(() => ({ status: "confirmed" as const, from: 1, to: 2 }));
    bus.subscribe(newReader);
    finish();
    await first;
    expect(await second).toEqual({ status: "rejected", reason: "notReady" });
    expect(newReader).not.toHaveBeenCalled();
  });
});
