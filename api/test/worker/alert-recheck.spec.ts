import { AlertRecheckService, alertCopy, formatLocalTime, MATERIAL_CHANGE_MIN } from '../../src/worker/application/alert-recheck.service';
import type { JourneyPlanRequest, TransitPlan } from '../../src/provider-gateway/domain/provider.types';

const NOW = new Date('2026-12-01T12:00:00.000Z');
const PREVIOUS = new Date('2026-12-01T12:42:00.000Z'); // 07:42 en Guayaquil (UTC-5)

function row(overrides: Record<string, unknown> = {}) {
  return {
    time_mode: 'ARRIVE_BY', requested_time: new Date('2026-12-01T13:30:00.000Z'), preference: 'BALANCED',
    max_walk_min: 12, extra_safety_margin_min: 0, recommended_leave_at: PREVIOUS,
    o_lat: -2.17, o_lon: -79.9, d_lat: -2.14, d_lon: -79.89, ...overrides,
  };
}

function service(rows: unknown[], plan: () => Promise<Partial<TransitPlan>>) {
  const seen: JourneyPlanRequest[] = [];
  const svc = new AlertRecheckService(
    { $queryRaw: async () => rows } as never,
    { plan: async (request: JourneyPlanRequest) => { seen.push(request); return plan() as Promise<TransitPlan>; } },
  );
  return { svc, seen };
}

describe('alert recheck (RF-043/044)', () => {
  it('replans with the stored request and reports an unchanged recommendation', async () => {
    const { svc, seen } = service([row()], async () => ({ recommendedLeaveAt: new Date(PREVIOUS.getTime() + 60_000).toISOString() }));

    await expect(svc.recheck('plan-1', NOW)).resolves.toEqual({ status: 'UNCHANGED', leaveAt: PREVIOUS.toISOString() });
    expect(seen[0]).toMatchObject({ timeMode: 'ARRIVE_BY', origin: { lat: -2.17, lon: -79.9 }, preference: 'BALANCED', maxWalkMin: 12, extraSafetyMarginMin: 0 });
  });

  it(`flags a change of ${MATERIAL_CHANGE_MIN}+ minutes and explains it`, async () => {
    const later = new Date(PREVIOUS.getTime() + 8 * 60_000).toISOString();
    const { svc } = service([row()], async () => ({ recommendedLeaveAt: later }));

    const outcome = await svc.recheck('plan-1', NOW);

    expect(outcome).toEqual({ status: 'CHANGED', previousLeaveAt: PREVIOUS.toISOString(), currentLeaveAt: later, deltaMin: 8 });
    const copy = alertCopy('alert-1', 'plan-1', outcome);
    expect(copy.title).toBe('Cambió tu hora de salida');
    expect(copy.body).toBe('Ahora recomendamos salir a las 07:50 (antes 07:42, 8 min más tarde).');
    expect(copy.payload).toMatchObject({ verification: 'CHANGED', deltaMin: 8, planId: 'plan-1' });
  });

  it('says "más temprano" when the new time is earlier', async () => {
    const earlier = new Date(PREVIOUS.getTime() - 5 * 60_000).toISOString();
    const { svc } = service([row()], async () => ({ recommendedLeaveAt: earlier }));
    const copy = alertCopy('a', 'p', await svc.recheck('p', NOW));
    expect(copy.body).toContain('5 min más temprano');
  });

  it('never claims "all good" when the planner fails or returns no time', async () => {
    for (const plan of [async () => { throw new Error('provider down'); }, async () => ({ recommendedLeaveAt: null })]) {
      const { svc } = service([row()], plan);
      const outcome = await svc.recheck('plan-1', NOW);
      expect(outcome).toEqual({ status: 'UNVERIFIED' });
      expect(alertCopy('a', 'p', outcome).body).toContain('No pudimos verificar las condiciones actuales');
    }
  });

  it('is not applicable without a recommended time, for "leave now" or unknown plans', async () => {
    const never = async () => { throw new Error('must not be called'); };
    for (const rows of [[], [row({ recommended_leave_at: null })], [row({ time_mode: 'LEAVE_NOW' })]]) {
      await expect(service(rows, never).svc.recheck('plan-1', NOW)).resolves.toEqual({ status: 'NOT_APPLICABLE' });
    }
  });

  it('does not replan a request whose target time already passed', async () => {
    const never = async () => { throw new Error('must not be called'); };
    const { svc } = service([row({ requested_time: new Date('2026-12-01T11:00:00.000Z') })], never);
    await expect(svc.recheck('plan-1', NOW)).resolves.toEqual({ status: 'UNVERIFIED' });
  });

  it('formats times in Guayaquil local time', () => {
    expect(formatLocalTime('2026-12-01T12:42:00.000Z')).toBe('07:42');
  });
});
