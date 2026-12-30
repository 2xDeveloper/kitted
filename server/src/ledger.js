import { DurableObject } from 'cloudflare:workers';

/**
 * The one place the counts live. A single instance handles requests one at a time, so two renders
 * can't both take the last free slot or slip past the spend cap together.
 */
export class Ledger extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS usage (
        subject TEXT NOT NULL, period TEXT NOT NULL, kind TEXT NOT NULL, used INTEGER NOT NULL,
        PRIMARY KEY (subject, period, kind)
      );
      CREATE TABLE IF NOT EXISTS spend (period TEXT PRIMARY KEY, micros INTEGER NOT NULL);
    `);
  }

  rendersUsed(subject, plan) {
    return this.#used(subject, plan === 'free' ? 'free' : today().month, 'render');
  }

  /**
   * Takes the cost up front, or refuses. Nothing changes on a refusal.
   * subject: who is counted. plan: 'free' or 'pro'. kind: 'render' or 'text'.
   * micros: estimated cost in millionths of a dollar. caps: spend caps, also in micros.
   * attemptLimit: for renders, how many can be asked for in a day, whether or not they work.
   */
  reserve({ subject, plan, kind, credits, micros, limit, caps, attemptLimit }) {
    const { day, month } = today();
    const spentToday = this.#spent(day);
    if (spentToday === null) this.#prune(day);

    const dayCap = plan === 'free' ? Math.min(caps.freeDay, caps.day) : caps.day;
    const monthCap = plan === 'free' ? Math.min(caps.freeMonth, caps.month) : caps.month;
    if ((spentToday ?? 0) + micros > dayCap || (this.#spent(month) ?? 0) + micros > monthCap) {
      return { ok: false, why: 'paused' };
    }

    const period = kind === 'text' ? day : plan === 'free' ? 'free' : month;
    const used = this.#used(subject, period, kind);
    if (used >= limit) return { ok: false, why: kind === 'text' ? 'slow_down' : 'limit', used, limit };

    if (kind === 'render') {
      if (this.#used(subject, day, 'attempt') >= attemptLimit) return { ok: false, why: 'slow_down' };
      this.#addUsage(subject, day, 'attempt', 1);
    }

    // A 4K render with one render left takes the one. The caller drops it to 2K.
    const take = Math.min(credits, limit - used);
    this.#addUsage(subject, period, kind, take);
    this.#addSpend(day, micros);
    this.#addSpend(month, micros);
    return { ok: true, subject, kind, period, day, month, credits: take, micros, used: used + take, limit };
  }

  /**
   * The user got nothing: gives back the render. keepMicros is what Google may still have charged,
   * so the caps stay honest, and the rest of the estimate comes back.
   */
  refund(ticket, keepMicros = 0) {
    this.sql.exec(
      'UPDATE usage SET used = MAX(0, used - ?) WHERE subject = ? AND period = ? AND kind = ?',
      ticket.credits, ticket.subject, ticket.period, ticket.kind,
    );
    this.#addSpend(ticket.day, keepMicros - ticket.micros);
    this.#addSpend(ticket.month, keepMicros - ticket.micros);
    return { used: Math.max(0, ticket.used - ticket.credits), limit: ticket.limit };
  }

  /** The render worked: replaces the estimate with what the model that ran really costs. */
  settle(ticket, actualMicros) {
    this.#addSpend(ticket.day, actualMicros - ticket.micros);
    this.#addSpend(ticket.month, actualMicros - ticket.micros);
  }

  /**
   * The app rejected a render, so the user gets it back, up to limit. Google already billed it, so the spend stays.
   * Returns how many renders are now used.
   */
  giveBack({ subject, plan, credits, limit }) {
    const period = plan === 'free' ? 'free' : today().month;
    const used = this.#used(subject, period, 'render');
    if (used < credits || this.#used(subject, period, 'giveback') + credits > limit) return used;
    this.#addUsage(subject, period, 'giveback', credits);
    this.#addUsage(subject, period, 'render', -credits);
    return used - credits;
  }

  #used(subject, period, kind) {
    const [row] = this.sql
      .exec('SELECT used FROM usage WHERE subject = ? AND period = ? AND kind = ?', subject, period, kind)
      .toArray();
    return row?.used ?? 0;
  }

  #addUsage(subject, period, kind, amount) {
    this.sql.exec(
      `INSERT INTO usage (subject, period, kind, used) VALUES (?, ?, ?, ?)
       ON CONFLICT (subject, period, kind) DO UPDATE SET used = used + excluded.used`,
      subject, period, kind, amount,
    );
  }

  #spent(period) {
    const [row] = this.sql.exec('SELECT micros FROM spend WHERE period = ?', period).toArray();
    return row?.micros ?? null;
  }

  #addSpend(period, micros) {
    this.sql.exec(
      `INSERT INTO spend (period, micros) VALUES (?, MAX(0, ?))
       ON CONFLICT (period) DO UPDATE SET micros = MAX(0, micros + ?)`,
      period, micros, micros,
    );
  }

  /** Runs on the first call of each day. Old daily counts and daily totals aren't needed any more. */
  #prune(day) {
    const cutoff = new Date(Date.now() - 40 * 86_400_000).toISOString().slice(0, 10);
    this.sql.exec("DELETE FROM usage WHERE kind IN ('text', 'attempt') AND period < ?", day);
    this.sql.exec('DELETE FROM spend WHERE length(period) = 10 AND period < ?', cutoff);
  }
}

function today() {
  const day = new Date().toISOString().slice(0, 10);
  return { day, month: day.slice(0, 7) };
}
