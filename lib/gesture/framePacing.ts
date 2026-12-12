const INTERVAL_MS = 1000 / 20;
const CALLBACK_JITTER_MS = 4;

export function captureDue(due: number, now: number) {
  return now + CALLBACK_JITTER_MS >= due;
}

// Follow the sampling clock instead of rounding every interval up to a
// camera frame. At 30 FPS this alternates 2 and 1 frames instead of 2 and 2.
export function nextCaptureTime(due: number, now: number) {
  if (now - due >= INTERVAL_MS) return now + INTERVAL_MS;
  return due + INTERVAL_MS;
}
