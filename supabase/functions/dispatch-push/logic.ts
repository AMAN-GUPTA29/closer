// Push dispatch logic, independent of Supabase/FCM so it can be unit tested.

export interface PushJob {
  notification_id: number;
  user_id: string;
  kind: string;
  group_id: string;
  group_name: string;
  actor_name: string | null;
  milestone_title: string | null;
  push_enabled: boolean;
  tokens: string[];
}

export interface PushMessage {
  title: string;
  body: string;
  /** Ids only. The app fetches content itself after authenticating. */
  data: Record<string, string>;
  /**
   * Android only gets the data, and the app draws the notification itself
   * (love notes: a pinned note on the lock screen). iPhone still shows
   * title and body.
   */
  androidDataOnly?: boolean;
}

export type SendResult = "ok" | "invalid" | "retry";

export interface DispatchDeps {
  claim(limit: number): Promise<PushJob[]>;
  send(token: string, message: PushMessage): Promise<SendResult>;
  complete(
    notificationId: number,
    outcome: "sent" | "skipped" | "retry" | "failed",
    invalidTokens: string[],
  ): Promise<void>;
}

/**
 * Builds the visible text. Never includes captions, photo content or
 * descriptions — only who did what in which group.
 */
export function buildMessage(job: PushJob, count = 1): PushMessage {
  const who = job.actor_name ?? "Someone";
  const group = job.group_name;
  const [title, body] = (() => {
    switch (job.kind) {
      case "photo_added":
        return [
          group,
          count > 1
            ? `${who} shared ${count} new photos`
            : `${who} shared a new photo`,
        ];
      case "member_joined":
        return [group, `${who} joined the group`];
      case "milestone_added":
        return [group, `${who} added a special moment`];
      case "love_note":
        // Never the note itself: the phone fetches it after signing in.
        return [group, `${who} sent you a love note 💗`];
      case "milestone_upcoming":
        return [
          group,
          job.milestone_title
            ? `Tomorrow: ${job.milestone_title}`
            : "A special moment is tomorrow",
        ];
      default:
        return [group, "New activity"];
    }
  })();
  return {
    title,
    body,
    data: {
      type: job.kind,
      group_id: job.group_id,
      notification_id: String(job.notification_id),
    },
    ...(job.kind === "love_note" ? { androidDataOnly: true } : {}),
  };
}

export interface DispatchResult {
  claimed: number;
  sent: number;
  skipped: number;
  retried: number;
  invalidTokens: number;
}

/**
 * Sends one batch. A notification counts as sent when at least one device
 * accepted it; tokens the provider rejects as invalid are retired; if every
 * device failed transiently the notification is retried with backoff.
 */
export async function runDispatch(
  deps: DispatchDeps,
  limit = 100,
): Promise<DispatchResult> {
  const jobs = await deps.claim(limit);
  const result: DispatchResult = {
    claimed: jobs.length,
    sent: 0,
    skipped: 0,
    retried: 0,
    invalidTokens: 0,
  };
  for (const batch of coalesce(jobs)) {
    const job = batch[0];
    const complete = async (
      outcome: "sent" | "skipped" | "retry" | "failed",
      invalid: string[],
    ) => {
      for (const j of batch) {
        await deps.complete(j.notification_id, outcome, invalid);
      }
    };
    if (!job.push_enabled || job.tokens.length === 0) {
      await complete("skipped", []);
      result.skipped += batch.length;
      continue;
    }
    const message = buildMessage(job, batch.length);
    const invalid: string[] = [];
    let delivered = false;
    let transient = false;
    for (const token of job.tokens) {
      let r: SendResult;
      try {
        r = await deps.send(token, message);
      } catch {
        r = "retry";
      }
      if (r === "ok") delivered = true;
      else if (r === "invalid") invalid.push(token);
      else transient = true;
    }
    result.invalidTokens += invalid.length;
    if (delivered) {
      await complete("sent", invalid);
      result.sent += batch.length;
    } else if (transient) {
      await complete("retry", invalid);
      result.retried += batch.length;
    } else {
      // Every token was invalid: nothing left to deliver to.
      await complete("skipped", invalid);
      result.skipped += batch.length;
    }
  }
  return result;
}

/**
 * Several photos shared at once by one person to one group become a single
 * push ("shared 3 new photos") instead of one per photo. Everything else is
 * sent on its own. Order is kept by each batch's first job.
 */
export function coalesce(jobs: PushJob[]): PushJob[][] {
  const batches: PushJob[][] = [];
  const photos = new Map<string, PushJob[]>();
  for (const job of jobs) {
    if (job.kind !== "photo_added") {
      batches.push([job]);
      continue;
    }
    const key = `${job.user_id}|${job.group_id}|${job.actor_name ?? ""}`;
    const batch = photos.get(key);
    if (batch) {
      batch.push(job);
    } else {
      const fresh = [job];
      photos.set(key, fresh);
      batches.push(fresh);
    }
  }
  return batches;
}
