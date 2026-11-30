import type { Reliability } from '../../provider-gateway/domain/provider.types';

/** Documented in context/specs/02_BUSINESS_RULES.md (BR-005, RF-080..083). */
export const RELIABILITY_RULES = {
  /** Observations needed in a route/weekday/time window before any score is shown. */
  minSamples: 10,
  /** Sample size at which the "enough data" component of the score is full. */
  fullSamples: 30,
  windowDays: 90,
  recentDays: 14,
  bucketMinutes: 30,
  validityHours: 24,
  /** A leg shorter or longer than this is a tapping mistake, not an observation. */
  minLegSec: 60,
  maxLegSec: 4 * 3600,
  timeZone: 'America/Guayaquil',
  weights: { spread: 0.35, consistency: 0.35, sample: 0.15, recency: 0.15 },
  highFrom: 75,
  mediumFrom: 50,
} as const;

export interface Observation {
  readonly observedAt: Date;
  readonly expectedSec: number | null;
  readonly actualSec: number;
}

export interface RouteMetric {
  readonly sampleSize: number;
  readonly p50Sec: number;
  readonly p90Sec: number;
  readonly medianSec: number;
  readonly dispersionSec: number;
  /** null while there is not enough evidence: never a made-up number. */
  readonly score: number | null;
}

export interface TimeWindow {
  /** 0 = Monday ... 6 = Sunday (same convention as commute_profiles.weekdays). */
  readonly dayOfWeek: number;
  /** HH:MM:00 at the start of the half hour. */
  readonly bucket: string;
}

export function windowOf(date: Date): TimeWindow {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: RELIABILITY_RULES.timeZone,
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
    weekday: 'short',
  }).formatToParts(date);
  const get = (type: string) => parts.find((part) => part.type === type)?.value ?? '';
  const minutes = Number(get('hour')) * 60 + Number(get('minute'));
  const start = Math.floor(minutes / RELIABILITY_RULES.bucketMinutes) * RELIABILITY_RULES.bucketMinutes;
  return {
    dayOfWeek: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].indexOf(get('weekday')),
    bucket: String(Math.floor(start / 60)).padStart(2, '0') + ':' + String(start % 60).padStart(2, '0') + ':00',
  };
}

export function percentile(sorted: readonly number[], p: number): number {
  if (sorted.length === 0) return 0;
  const position = (sorted.length - 1) * p;
  const low = Math.floor(position);
  const high = Math.ceil(position);
  return sorted[low]! + (sorted[high]! - sorted[low]!) * (position - low);
}

/** Aggregates the observations of one window. Pure: the clock is a parameter. */
export function computeMetric(observations: readonly Observation[], now: Date): RouteMetric {
  const actual = observations.map((item) => item.actualSec).sort((a, b) => a - b);
  const p50 = percentile(actual, 0.5);
  const p90 = percentile(actual, 0.9);
  const metric = {
    sampleSize: observations.length,
    p50Sec: Math.round(p50),
    p90Sec: Math.round(p90),
    medianSec: Math.round(p50),
    dispersionSec: Math.round(p90 - p50),
  };
  const expected = observations
    .map((item) => item.expectedSec)
    .filter((value): value is number => value !== null && value > 0)
    .sort((a, b) => a - b);
  // Without enough observations, or without an expected time to compare with, there is no score.
  if (observations.length < RELIABILITY_RULES.minSamples || expected.length < RELIABILITY_RULES.minSamples || p50 <= 0) {
    return { ...metric, score: null };
  }
  const weights = RELIABILITY_RULES.weights;
  const expectedMedian = percentile(expected, 0.5);
  const spread = 1 - Math.min(1, (p90 - p50) / p50);
  const consistency = 1 - Math.min(1, Math.abs(p50 - expectedMedian) / expectedMedian);
  const sample = Math.min(1, observations.length / RELIABILITY_RULES.fullSamples);
  const recentSince = now.getTime() - RELIABILITY_RULES.recentDays * 86_400_000;
  const recency = observations.filter((item) => item.observedAt.getTime() >= recentSince).length / observations.length;
  const score = Math.round(100 * (weights.spread * spread + weights.consistency * consistency + weights.sample * sample + weights.recency * recency));
  return { ...metric, score: Math.max(0, Math.min(100, score)) };
}

export function levelOf(score: number): 'HIGH' | 'MEDIUM' | 'LOW' {
  if (score >= RELIABILITY_RULES.highFrom) return 'HIGH';
  return score >= RELIABILITY_RULES.mediumFrom ? 'MEDIUM' : 'LOW';
}

/**
 * Reliability of a whole option: every transit leg needs evidence, and the weakest
 * leg sets the score. A walk-only option has nothing to measure.
 */
export function optionReliability(legMetrics: ReadonlyArray<Pick<RouteMetric, 'score' | 'sampleSize'> | null>): Reliability {
  const known = legMetrics.filter((metric): metric is Pick<RouteMetric, 'score' | 'sampleSize'> => metric !== null);
  const sampleSize = known.length === 0 ? null : Math.min(...known.map((metric) => metric.sampleSize));
  if (legMetrics.length === 0 || known.length !== legMetrics.length || known.some((metric) => metric.score === null)) {
    return withExplanation({ score: null, level: null, sampleSize });
  }
  const score = Math.min(...known.map((metric) => metric.score as number));
  return withExplanation({ score, level: levelOf(score), sampleSize });
}

export function withExplanation(reliability: Reliability): Reliability {
  return { ...reliability, explanation: explainReliability(reliability) };
}

/** RF-083: plain language, never a probability. */
export function explainReliability(reliability: Pick<Reliability, 'score' | 'level' | 'sampleSize'>): string {
  const needed = RELIABILITY_RULES.minSamples;
  if (reliability.score === null || reliability.level === null) {
    const seen = reliability.sampleSize ?? 0;
    return seen > 0
      ? 'Todavía no hay suficientes viajes parecidos para medir la fiabilidad (' + seen + ' de ' + needed + ' necesarios). No la estimamos para no inventarla.'
      : 'Todavía no hay viajes registrados en este horario para medir la fiabilidad. No la estimamos para no inventarla.';
  }
  const trips = String(reliability.sampleSize ?? 0) + ' viajes parecidos';
  const tail = ' Es un indicador de 0 a 100, no una probabilidad.';
  switch (reliability.level) {
    case 'HIGH':
      return 'Fiabilidad alta (' + reliability.score + '/100): en ' + trips + ', el tiempo real casi siempre se pareció al esperado.' + tail;
    case 'MEDIUM':
      return 'Fiabilidad media (' + reliability.score + '/100): en ' + trips + ', el tiempo real a veces se alejo del esperado.' + tail;
    default:
      return 'Fiabilidad baja (' + reliability.score + '/100): en ' + trips + ', el tiempo real varió mucho respecto al esperado; conviene salir con margen.' + tail;
  }
}
