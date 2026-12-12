import type { GestureSensitivity } from "@/lib/types";

export interface HeadTiltSample {
  timestamp: number;
  facePresent: boolean;
  rollDegrees: number;
  quality: number;
}

export interface HeadTiltDetection {
  direction: "left" | "right";
  confidence: number;
}

export type HeadTiltDetectorState =
  | "calibrating"
  | "ready"
  | "holding"
  | "cooldown";

export interface HeadTiltMetrics {
  state: HeadTiltDetectorState;
  facePresent: boolean;
  rollDegrees: number;
  neutralRollDegrees: number;
  direction?: "left" | "right";
  progress: number;
}

interface HeadTiltConfig {
  enterDegrees: number;
  holdDegrees: number;
  neutralDegrees: number;
}

const sensitivityConfig: Record<GestureSensitivity, HeadTiltConfig> = {
  low: {
    enterDegrees: 15,
    holdDegrees: 12,
    neutralDegrees: 5,
  },
  medium: {
    enterDegrees: 8,
    holdDegrees: 6.4,
    neutralDegrees: 5,
  },
  high: {
    enterDegrees: 10,
    holdDegrees: 7.5,
    neutralDegrees: 6,
  },
};

const CALIBRATION_MIN_SAMPLES = 4;
const CALIBRATION_MIN_DURATION = 250;
const CALIBRATION_MAX_RANGE = 5;
const MAX_SAMPLE_GAP = 300;
const MIN_HOLD_SAMPLES = 2;
// Large abrupt jumps need median confirmation. Normal tilts can start
// on the first raw observation and confirm on the next filtered sample.
const MAX_DIRECT_STEP_DEGREES = 14;
const MIN_RESET_SAMPLES = 2;
const BASELINE_ADAPTATION_MS = 30_000;
const MIN_QUALITY = 0.25;

function clampUnit(value: number) {
  return Math.min(1, Math.max(0, value));
}

function median(values: number[]) {
  if (!values.length) return 0;
  const sorted = [...values].sort((left, right) => left - right);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2
    ? sorted[middle]
    : (sorted[middle - 1] + sorted[middle]) / 2;
}

function range(values: number[]) {
  return values.length ? Math.max(...values) - Math.min(...values) : Infinity;
}

export class HeadTiltDetector {
  private sensitivity: GestureSensitivity;
  private state: HeadTiltDetectorState = "calibrating";
  private calibration: HeadTiltSample[] = [];
  private recentRolls: number[] = [];
  private neutralRoll = 0;
  private currentRoll = 0;
  private currentFacePresent = false;
  private candidateDirection?: "left" | "right";
  private holdSamples = 0;
  private neutralStartedAt = Number.NEGATIVE_INFINITY;
  private neutralSamples = 0;
  private lastTimestamp = Number.NEGATIVE_INFINITY;
  private lastValidAt = Number.NEGATIVE_INFINITY;
  private tiltDegrees?: number;

  constructor(sensitivity: GestureSensitivity = "medium") {
    this.sensitivity = sensitivity;
  }

  setSensitivity(sensitivity: GestureSensitivity) {
    if (this.sensitivity === sensitivity) return;
    this.sensitivity = sensitivity;
    this.resetMotion();
  }

  setTiltDegrees(degrees?: number) {
    const next = degrees !== undefined && Number.isFinite(degrees)
      ? Math.min(25, Math.max(3, degrees)) : undefined;
    if (next === this.tiltDegrees) return;
    this.tiltDegrees = next;
    this.resetMotion();
  }

  // Interrupt stale motion without relearning a user's comfortable posture.
  resetMotion() {
    this.recentRolls = [];
    this.clearCandidate();
    this.neutralSamples = 0;
    this.neutralStartedAt = Number.NEGATIVE_INFINITY;
    if (this.state !== "calibrating") this.state = "cooldown";
  }

  private getConfig(): HeadTiltConfig {
    const config = sensitivityConfig[this.sensitivity];
    const enterDegrees = this.tiltDegrees ?? config.enterDegrees;
    return { ...config, enterDegrees, holdDegrees: enterDegrees * 0.8,
      neutralDegrees: Math.min(config.neutralDegrees, enterDegrees * 0.4) };
  }

  reset() {
    this.state = "calibrating";
    this.calibration = [];
    this.recentRolls = [];
    this.neutralRoll = 0;
    this.currentRoll = 0;
    this.currentFacePresent = false;
    this.clearCandidate();
    this.neutralStartedAt = Number.NEGATIVE_INFINITY;
    this.neutralSamples = 0;
    this.lastTimestamp = Number.NEGATIVE_INFINITY;
    this.lastValidAt = Number.NEGATIVE_INFINITY;
  }

  push(input: HeadTiltSample): HeadTiltDetection | undefined {
    if (
      !Number.isFinite(input.timestamp) ||
      input.timestamp <= this.lastTimestamp
    ) {
      return undefined;
    }

    const gap = input.timestamp - this.lastTimestamp;
    this.lastTimestamp = input.timestamp;
    const valid =
      input.facePresent &&
      Number.isFinite(input.rollDegrees) &&
      Number.isFinite(input.quality) &&
      input.quality >= MIN_QUALITY &&
      Math.abs(input.rollDegrees) <= 45;
    this.currentFacePresent = valid;

    if (!valid) {
      this.recentRolls = [];
      this.clearCandidate();
      if (this.state === "holding") this.state = "ready";
      this.neutralStartedAt = Number.NEGATIVE_INFINITY;
      this.neutralSamples = 0;
      if (this.state === "calibrating") this.calibration = [];
      return undefined;
    }

    const previousValidAt = this.lastValidAt;
    if (gap > MAX_SAMPLE_GAP) {
      this.recentRolls = [];
      this.clearCandidate();
      this.neutralSamples = 0;
      this.neutralStartedAt = Number.NEGATIVE_INFINITY;
      if (this.state === "holding") this.state = "ready";
      if (this.state === "calibrating") this.calibration = [];
    }

    const previousRoll = this.recentRolls.at(-1);
    this.recentRolls.push(input.rollDegrees);
    this.recentRolls = this.recentRolls.slice(-3);
    this.currentRoll = median(this.recentRolls);
    this.lastValidAt = input.timestamp;

    if (this.state === "calibrating") {
      this.calibration.push({ ...input, rollDegrees: this.currentRoll });
      this.calibration = this.calibration.filter(
        (sample) => input.timestamp - sample.timestamp <= 1_000,
      );
      const stable = this.calibration;
      const duration =
        (stable.at(-1)?.timestamp ?? 0) -
        (stable[0]?.timestamp ?? 0);
      if (
        stable.length >= CALIBRATION_MIN_SAMPLES &&
        duration >= CALIBRATION_MIN_DURATION &&
        range(stable.map((sample) => sample.rollDegrees)) <=
          CALIBRATION_MAX_RANGE
      ) {
        this.neutralRoll = median(
          stable.map((sample) => sample.rollDegrees),
        );
        this.state = "ready";
        this.calibration = [];
        this.recentRolls = [this.currentRoll];
      }
      return undefined;
    }

    const config = this.getConfig();
    const delta = this.currentRoll - this.neutralRoll;
    const rawDelta = input.rollDegrees - this.neutralRoll;

    if (this.state === "cooldown") {
      this.updateCooldown(input.timestamp, rawDelta, config);
      return undefined;
    }

    if (this.state === "ready") {
      if (Math.abs(rawDelta) < config.enterDegrees) {
        if (gap <= MAX_SAMPLE_GAP && Math.abs(rawDelta) <= config.neutralDegrees) {
          this.adaptNeutral(input.timestamp, delta, config, previousValidAt);
        }
        return undefined;
      }
      const jump = previousRoll !== undefined &&
        Math.abs(input.rollDegrees - previousRoll) > MAX_DIRECT_STEP_DEGREES;
      if (jump && (Math.abs(delta) < config.enterDegrees || Math.sign(rawDelta) !== Math.sign(delta))) {
        return undefined;
      }
      this.state = "holding";
      this.candidateDirection = rawDelta < 0 ? "left" : "right";
      this.holdSamples = 1;
      return undefined;
    }

    const direction = delta < 0 ? "left" : "right";
    if (
      direction !== this.candidateDirection ||
      Math.abs(delta) < config.holdDegrees ||
      Math.abs(rawDelta) < config.holdDegrees ||
      Math.sign(rawDelta) !== Math.sign(delta)
    ) {
      this.state = "ready";
      this.clearCandidate();
      return undefined;
    }

    this.holdSamples += 1;
    if (this.holdSamples < MIN_HOLD_SAMPLES) {
      return undefined;
    }

    const detection: HeadTiltDetection = {
      direction,
      confidence: clampUnit(
        0.75 + (Math.abs(delta) - config.enterDegrees) / 24,
      ),
    };
    this.state = "cooldown";
    this.neutralStartedAt = Number.NEGATIVE_INFINITY;
    this.neutralSamples = 0;
    this.clearCandidate();
    return detection;
  }

  getMetrics(): HeadTiltMetrics {
    const calibrationDuration =
      (this.calibration.at(-1)?.timestamp ?? 0) -
      (this.calibration[0]?.timestamp ?? 0);
    const progress =
      this.state === "calibrating"
        ? Math.min(
            clampUnit(
              this.calibration.length / CALIBRATION_MIN_SAMPLES,
            ),
            clampUnit(
              calibrationDuration / CALIBRATION_MIN_DURATION,
            ),
          )
        : this.state === "holding"
          ? clampUnit(this.holdSamples / MIN_HOLD_SAMPLES)
          : 0;
    return {
      state: this.state,
      facePresent: this.currentFacePresent,
      rollDegrees: this.currentRoll,
      neutralRollDegrees: this.neutralRoll,
      direction:
        this.state === "holding" ? this.candidateDirection : undefined,
      progress,
    };
  }

  private updateCooldown(
    timestamp: number,
    delta: number,
    config: HeadTiltConfig,
  ) {
    if (Math.abs(delta) > config.neutralDegrees) {
      this.neutralStartedAt = Number.NEGATIVE_INFINITY;
      this.neutralSamples = 0;
      return;
    }

    if (!Number.isFinite(this.neutralStartedAt)) {
      this.neutralStartedAt = timestamp;
      this.neutralSamples = 1;
    } else {
      this.neutralSamples += 1;
    }

    if (this.neutralSamples >= MIN_RESET_SAMPLES) {
      this.state = "ready";
      this.neutralStartedAt = Number.NEGATIVE_INFINITY;
      this.neutralSamples = 0;
      this.currentRoll = this.neutralRoll + delta;
      this.recentRolls = [this.currentRoll];
    }
  }

  private adaptNeutral(
    timestamp: number,
    delta: number,
    config: HeadTiltConfig,
    previousValidAt: number,
  ) {
    if (Math.abs(delta) > config.neutralDegrees) return;
    const elapsed = Number.isFinite(previousValidAt)
      ? Math.max(0, timestamp - previousValidAt)
      : 0;
    const alpha = clampUnit(elapsed / BASELINE_ADAPTATION_MS);
    this.neutralRoll += delta * alpha;
  }

  private clearCandidate() {
    this.candidateDirection = undefined;
    this.holdSamples = 0;
  }
}
