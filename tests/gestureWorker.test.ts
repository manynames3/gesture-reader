import { expect, it, vi } from "vitest";

// Only the model output is synthetic. Exercise the actual worker, including
// mirrored coordinates, aspect correction, mode changes and frame disposal.
const model = vi.hoisted(() => ({
  face: vi.fn(), hand: vi.fn(), close: vi.fn(),
}));
vi.mock("@mediapipe/tasks-vision", () => ({
  FilesetResolver: { forVisionTasks: async () => ({}) },
  FaceLandmarker: { createFromOptions: async () => ({ detectForVideo: model.face, close: model.close }) },
  GestureRecognizer: { createFromOptions: async () => ({ recognizeForVideo: model.hand, close: model.close }) },
}));

it("turns both ways from camera-space landmarks, isolates modes and releases every frame", async () => {
  const postMessage = vi.fn();
  const worker = { postMessage, location: { href: "https://localhost/worker.js" },
    onmessage: vi.fn<(event: { data: unknown }) => Promise<void>>() };
  vi.stubGlobal("self", worker);
  vi.stubGlobal("OffscreenCanvas", class {});
  try {
    await import("@/lib/gesture/gesture.worker");
    const send = (data: unknown) => worker.onmessage({ data });
    let timestamp = 0;
    const frame = async () => {
      const bitmap = { width: 640, height: 360, close: vi.fn() };
      await send({ type: "frame", bitmap, timestamp: timestamp += 65 });
      expect(bitmap.close).toHaveBeenCalledOnce();
      expect(postMessage).toHaveBeenLastCalledWith(expect.objectContaining({ type: "frameDone" }));
    };
    await send({ type: "initialize", mode: "head", sensitivity: "medium", headTiltDegrees: 8 });
    expect(postMessage).toHaveBeenLastCalledWith({ type: "ready" });
    for (const roll of [0, 0, 0, 0, 0, 0, 9, 9, 9, 0, 0, -9, -9]) {
      const tilt = Math.tan(roll * Math.PI / 180) * 15 / 360;
      const face = Array.from({ length: 478 }, () => ({ x: .5, y: .5 }));
      for (const i of [33, 133, 159, 145]) face[i] = { x: .5 - 15 / 640, y: .5 + tilt };
      for (const i of [362, 263, 386, 374]) face[i] = { x: .5 + 15 / 640, y: .5 - tilt };
      model.face.mockReturnValue({ faceLandmarks: [face] });
      await frame();
    }
    await send({ type: "settings", mode: "palm", sensitivity: "medium" });
    expect(model.close).toHaveBeenCalledOnce();
    for (const x of [.61, .53, .45, .32, .4, .5, .5, .57, .65, .7]) {
      const hand = Array.from({ length: 21 }, () => ({ x, y: .52 }));
      hand[0].y = .7;
      for (const i of [8, 12, 16, 20]) {
        hand[i - 2].y = .42;
        hand[i].y = .28;
      }
      model.hand.mockReturnValue({ landmarks: [hand],
        gestures: [[{ categoryName: "Open_Palm", score: .92 }]] });
      await frame();
    }
    expect(postMessage.mock.calls.flatMap(([event]) =>
      event.type === "gesture" ? [[event.source, event.direction]] : [])).toEqual([
      ["headTilt", "right"], ["headTilt", "left"], ["palmSwipe", "right"], ["palmSwipe", "left"],
    ]);
  } finally {
    vi.unstubAllGlobals();
  }
});
