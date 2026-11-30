import { computeMetric, explainReliability, levelOf, Observation, optionReliability, percentile, RELIABILITY_RULES, windowOf } from '../../src/reliability/domain/reliability';
import { ReliabilityService } from '../../src/reliability/application/reliability.service';
import type { JourneyOption } from '../../src/provider-gateway/domain/provider.types';

const NOW = new Date('2026-11-30T15:00:00Z');
const day = (n: number) => new Date(NOW.getTime() - n * 86_400_000);
function observations(count: number, actualSec: (i: number) => number, expectedSec: number | null = 1200, daysAgo = (i: number) => i): Observation[] {
  return Array.from({ length: count }, (_, i) => ({ observedAt: day(daysAgo(i)), expectedSec, actualSec: actualSec(i) }));
}

describe('computeMetric', () => {
  it('gives no score below the minimum evidence, however good the few trips look', () => {
    const metric = computeMetric(observations(RELIABILITY_RULES.minSamples - 1, () => 1200), NOW);
    expect(metric.score).toBeNull();
    expect(metric.sampleSize).toBe(9);
    expect(metric.p50Sec).toBe(1200);
  });

  it('gives no score when there is nothing to compare the trips with', () => {
    expect(computeMetric(observations(30, () => 1200, null), NOW).score).toBeNull();
  });

  it('scores a steady route that matches its expected time as high', () => {
    const metric = computeMetric(observations(30, () => 1200, 1200, (i) => i % 10), NOW);
    expect(metric.score).toBe(100);
    expect(levelOf(metric.score!)).toBe('HIGH');
  });

  it('lowers the score for scattered and late trips', () => {
    const steady = computeMetric(observations(30, () => 1200, 1200, (i) => i % 10), NOW).score!;
    const scattered = computeMetric(observations(30, (i) => (i % 2 === 0 ? 900 : 2400), 1200, (i) => i % 10), NOW).score!;
    const late = computeMetric(observations(30, () => 2000, 1200, (i) => i % 10), NOW).score!;
    expect(scattered).toBeLessThan(steady);
    expect(late).toBeLessThan(steady);
    expect(scattered).toBeGreaterThanOrEqual(0);
  });

  it('values recent and plentiful evidence over old and scarce', () => {
    const fresh = computeMetric(observations(30, () => 1200, 1200, (i) => i % 10), NOW).score!;
    const old = computeMetric(observations(30, () => 1200, 1200, (i) => 40 + i), NOW).score!;
    const few = computeMetric(observations(10, () => 1200, 1200, (i) => i), NOW).score!;
    expect(old).toBeLessThan(fresh);
    expect(few).toBeLessThan(fresh);
  });
});

describe('windowOf and percentile', () => {
  it('uses the Guayaquil clock and half-hour buckets, Monday = 0', () => {
    expect(windowOf(new Date('2026-11-30T13:47:00Z'))).toEqual({ dayOfWeek: 0, bucket: '08:30:00' }); // Mon 08:47 local
    expect(windowOf(new Date('2026-12-01T04:59:00Z'))).toEqual({ dayOfWeek: 0, bucket: '23:30:00' }); // still Monday locally
  });
  it('interpolates percentiles', () => {
    expect(percentile([10, 20, 30, 40], 0.5)).toBe(25);
    expect(percentile([], 0.9)).toBe(0);
  });
});

describe('optionReliability and explanations (RF-082/083)', () => {
  it('has nothing to say about an option without measured transit legs, and says so', () => {
    const none = optionReliability([]);
    expect(none).toMatchObject({ score: null, level: null, sampleSize: null });
    expect(none.explanation).toContain('No la estimamos para no inventarla');
  });

  it('needs evidence on every transit leg and is limited by the weakest one', () => {
    expect(optionReliability([{ score: 90, sampleSize: 40 }, null]).score).toBeNull();
    expect(optionReliability([{ score: 90, sampleSize: 40 }, { score: null, sampleSize: 4 }]).score).toBeNull();
    const result = optionReliability([{ score: 90, sampleSize: 40 }, { score: 62, sampleSize: 15 }]);
    expect(result).toMatchObject({ score: 62, level: 'MEDIUM', sampleSize: 15 });
  });

  it('explains partial evidence with how many trips are still missing', () => {
    const text = explainReliability({ score: null, level: null, sampleSize: 4 });
    expect(text).toContain('4 de ' + RELIABILITY_RULES.minSamples);
  });

  it('never presents the index as a probability', () => {
    for (const score of [90, 60, 20]) {
      const text = explainReliability({ score, level: levelOf(score), sampleSize: 25 });
      expect(text).toContain(String(score) + '/100');
      expect(text).toContain('no una probabilidad');
    }
  });
});

describe('ReliabilityService.enrich', () => {
  const leg = (routeId: string | null, mode: 'WALK' | 'TRANSIT') => ({ mode, routeId, sequence: 0, durationMin: 10, departureAt: null, arrivalAt: null, instructions: [], fromStopId: null, toStopId: null, from: { lat: 0, lon: 0 }, to: { lat: 0, lon: 0 } } as JourneyOption['legs'][number]);
  const option = (legs: JourneyOption['legs']): JourneyOption => ({ id: 'o', durationMin: 30, walkMin: 5, transfers: 0, reliability: { score: 99, level: 'HIGH', sampleSize: 500 }, dataQuality: {} as never, legs });
  const build = (metrics: Array<{ routeId: string; score: number | null; sampleSize: number }>, failing = false) =>
    new ReliabilityService({ metricsFor: async () => { if (failing) throw new Error('db down'); return metrics; } } as never, {} as never);

  it('drops reliability a provider claimed without evidence of ours', async () => {
    const [result] = await build([]).enrich([option([leg(null, 'WALK')])], NOW);
    expect(result!.reliability).toMatchObject({ score: null, level: null, sampleSize: null });
  });

  it('uses stored metrics only when they are enough, and survives the database failing', async () => {
    const transit = option([leg('r1', 'WALK'), leg('r1', 'TRANSIT')]);
    const enough = await build([{ routeId: 'r1', score: 80, sampleSize: 25 }]).enrich([transit], NOW);
    expect(enough[0]!.reliability).toMatchObject({ score: 80, level: 'HIGH', sampleSize: 25 });
    const thin = await build([{ routeId: 'r1', score: null, sampleSize: 3 }]).enrich([transit], NOW);
    expect(thin[0]!.reliability.score).toBeNull();
    expect(thin[0]!.reliability.explanation).toContain('3 de ' + RELIABILITY_RULES.minSamples);
    const broken = await build([], true).enrich([transit], NOW);
    expect(broken[0]!.reliability.score).toBeNull();
  });

  it('does not record observations without location-history consent', async () => {
    let recorded = 0;
    const service = new ReliabilityService({ recordJourney: async () => { recorded += 1; return 1; } } as never, { hasLocationConsent: async () => false } as never);
    expect(await service.recordCompletedJourney('u', 'j')).toBe(0);
    expect(recorded).toBe(0);
    const allowed = new ReliabilityService({ recordJourney: async () => { recorded += 1; return 2; } } as never, { hasLocationConsent: async () => true } as never);
    expect(await allowed.recordCompletedJourney('u', 'j')).toBe(2);
  });
});
