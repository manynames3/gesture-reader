import { expect, it } from "vitest";
import { captureDue, nextCaptureTime } from "@/lib/gesture/framePacing";

it.each([8, 12, 15, 20, 24, 25, 30, 60])("keeps a %i FPS source near camera speed or 20 FPS", fps => {
  let next = 0;
  let count = 0;
  for (let i = 0; i < fps * 10; i++) {
    const now = i * 1000 / fps + Math.sin(i * 8) * 2;
    if (!captureDue(next, now)) continue;
    next = nextCaptureTime(next, now);
    count++;
  }
  expect(count).toBeGreaterThanOrEqual(Math.min(20, fps) * 10 - 1);
  expect(count).toBeLessThanOrEqual(200);
});

it("does not catch up in a burst after startup, a stall, or backgrounding", () => {
  expect(nextCaptureTime(0, 10_000)).toBe(10_050);
  expect(nextCaptureTime(150, 500)).toBe(550);
});
