import {
  callerPublishableKey,
  selectNamedSupabaseKey,
} from "./supabase_keys.ts";

type Data = Record<string, unknown>;
type Env = (name: string) => string | undefined;
type Transport = typeof fetch;

function requireValue(condition: unknown): asserts condition {
  if (!condition) throw new Error("Unavailable");
}

function positive(n: unknown): n is number {
  return typeof n === "number" && Number.isSafeInteger(n) && n > 0;
}

function uuid(id: unknown): id is string {
  return typeof id === "string" &&
    /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(id);
}

function object(value: unknown): Data {
  requireValue(value && typeof value === "object" && !Array.isArray(value));
  return value as Data;
}

function response(status: string, code = 200, data: Data = {}) {
  return Response.json({ status, ...data }, {
    status: code,
    headers: { "Cache-Control": "no-store" },
  });
}

async function signedEvent(
  request: Request,
  key: string,
): Promise<Data | null> {
  // Kisi's Event Webhook schema prefixes the MAC with the algorithm.
  const header = request.headers.get("X-Signature") ?? "";
  if (!header.startsWith("sha256=")) return null;
  const signature = header.slice("sha256=".length);
  if (key.length < 32) return null;
  const hex = /^[0-9a-f]{64}$/i.test(signature);
  if (!hex && !/^[A-Za-z0-9+/]{43}=$/.test(signature)) return null;
  const bytes = new Uint8Array(await request.arrayBuffer());
  if (!bytes.length || bytes.length > 65536) return null;
  const secret = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(key),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const digest = hex
    ? Uint8Array.from(
      signature.match(/../g)!,
      (s) => parseInt(s, 16),
    )
    : Uint8Array.from(atob(signature), (c) => c.charCodeAt(0));
  if (!await crypto.subtle.verify("HMAC", secret, digest, bytes)) return null;
  return object(JSON.parse(new TextDecoder().decode(bytes)));
}

// Provider events, credentials and access rights are deliberately confined to
// the server. No caller-controlled provider paths, identities or lock IDs.
export function readerHandler(
  events: boolean,
  env: Env,
  transport: Transport = fetch,
) {
  // Limit bursts in this worker. Other workers and the admin dashboard
  // share the provider quota, so also handle an explicit 429 below.
  const starts: number[] = [];
  const pause = (ms: number) =>
    new Promise<void>((resolve) => setTimeout(resolve, ms));
  const takeSlot = async () => {
    while (starts.length >= 5) {
      const delay = 1050 - (performance.now() - starts[0]);
      if (delay <= 0) starts.shift();
      else await pause(Math.ceil(delay));
    }
    starts.push(performance.now());
  };

  return async (req: Request): Promise<Response> => {
    if (req.method !== "POST") return response("invalid", 405);
    try {
      const org = Number(env("KISI_ORGANIZATION_ID"));
      const place = Number(env("KISI_PLACE_ID"));
      const group = Number(env("KISI_GROUP_ID"));
      const door = Number(env("KISI_LOCK_ID"));
      const location = Number(env("KISI_LOCATION_ID"));
      const mode = env("KISI_PAYMENT_MODE");
      const domain = env("KISI_ALIAS_DOMAIN") ?? "";
      const apiKey = env("KISI_API_KEY");
      const signatureKey = env("KISI_EVENT_SECRET") ?? "";
      const base = env("SUPABASE_URL")?.replace(/\/$/, "");
      const keyName = env("CLEANSTREAM_KISI_SECRET_KEY_NAME");
      // Only a component-specific Supabase key may call the private RPC.
      // The provider gets a separate Kisi credential or no request at all.
      requireValue(keyName && /^cleanstream_(dev|prod)_kisi$/.test(keyName));
      const service = selectNamedSupabaseKey(
        keyName,
        env("SUPABASE_SECRET_KEYS"),
        "secret",
      );
      requireValue(
        [org, place, group, door, location].every(positive) &&
          signatureKey.length >= 32 && base && service,
      );

      const send = async (
        url: string,
        headers: Record<string, string>,
        method: string,
        body?: Data,
      ) => {
        const call = () =>
          transport(url, {
            method,
            headers: { ...headers, "Content-Type": "application/json" },
            body: body ? JSON.stringify(body) : undefined,
            redirect: "error",
            signal: AbortSignal.timeout(4500),
          });
        let result = await call();
        // Only Kisi reads and idempotent revocations may be retried.
        // Never replay credential/role creation or a database mutation.
        if (
          result.status === 429 && (method === "GET" || method === "DELETE")
        ) {
          const retry = Number(result.headers.get("Retry-After") ?? "1");
          await result.body?.cancel();
          requireValue(Number.isFinite(retry) && retry >= 0 && retry <= 2);
          await pause(Math.max(1050, retry * 1000));
          await takeSlot();
          result = await call();
        }
        if (method === "DELETE" && result.status === 404) {
          await result.body?.cancel();
          return null;
        }
        requireValue(result.ok);
        return result.status === 204 ? null : await result.json();
      };

      const provider = async (
        path: string,
        body?: Data,
        method = body ? "POST" : "GET",
      ) => {
        requireValue(
          apiKey && !apiKey.startsWith("sb_") &&
            apiKey !== service && apiKey !== env("SUPABASE_SERVICE_ROLE_KEY") &&
            apiKey !== signatureKey,
        );
        await takeSlot();
        return send(
          "https://api.kisi.io/" + path,
          { Authorization: "KISI-LOGIN " + apiKey },
          method,
          body,
        );
      };

      const db = async (action: string, data: Data) => {
        const headers: Record<string, string> = { apikey: service! };
        return object(
          await send(base + "/rest/v1/rpc/kisi_entry", headers, "POST", {
            p_action: action,
            p_data: { ...data, door },
          }),
        );
      };

      const admission = async () => {
        const authorization = req.headers.get("Authorization");
        requireValue(authorization && /^Bearer \S+$/i.test(authorization));
        // This existing RPC checks the signed bearer, current auth.sessions
        // row, account restrictions, MFA and acceptance of current terms.
        const result = object(
          await send(
            base + "/rest/v1/rpc/get_admission_status",
            {
              apikey: callerPublishableKey(
                env,
                "CLEANSTREAM_KISI_PUBLISHABLE_KEY_NAME",
              ),
              Authorization: authorization,
            },
            "POST",
            {},
          ),
        );
        if (
          !uuid(result.subject_id) || result.account_access !== "eligible" ||
          result.next_step !== "home"
        ) return null;
        return result.subject_id;
      };

      const revoke = async (row: Data) => {
        const operations = [];
        if (positive(row.assignment)) {
          operations.push(
            provider("role_assignments/" + row.assignment, undefined, "DELETE"),
          );
        }
        if (positive(row.login)) {
          operations.push(provider("logins/" + row.login, undefined, "DELETE"));
        }
        const removed = await Promise.allSettled(operations);
        requireValue(removed.every((item) => item.status === "fulfilled"));
      };

      const close = async (row: Data) => {
        if (row.status !== "ok") return;
        await revoke(row);
        await db("close", { customer: row.customer, attempt: row.attempt });
      };

      const record = async (event: Data, prior?: Data) => {
        if (
          event.type !== "lock.unlock" || event.success !== true ||
          event.actor_type !== "User" || !positive(event.actor_id) ||
          event.organization_id !== org || event.place_id !== place ||
          event.object_type !== "Lock" || event.object_id !== door ||
          !uuid(event.uuid) || typeof event.created_at !== "string" ||
          !/(Z|[+-]\d\d:\d\d)$/.test(event.created_at) ||
          !Number.isFinite(Date.parse(event.created_at))
        ) return;
        if (
          prior &&
          (prior.actor !== event.actor_id ||
            prior.login !== event.authenticated_by_id ||
            event.authenticated_by_type !== "Login")
        ) return;
        if (
          event.authenticated_by_type != null &&
          event.authenticated_by_type !== "Login"
        ) return;
        const tapped = await db("tap", {
          actor: event.actor_id,
          event: event.uuid,
          time: event.created_at,
          login: event.authenticated_by_id ?? null,
        });
        if (tapped.status === "ok" && !tapped.closed) await close(tapped);
      };

      if (events) {
        const event = await signedEvent(req, signatureKey);
        if (!event) return response("invalid", 401);
        await record(event);
        return response("received");
      }

      if (!req.headers.has("Authorization")) return response("restricted", 401);
      const body = object(await req.json());
      const { attempt, action, platform } = body;
      if (
        !uuid(attempt) || (action !== "request" && action !== "close") ||
        (platform !== "android" && platform !== "iOS")
      ) return response("invalid", 400);
      const customer = await admission();
      if (!customer) return response("restricted");
      const context = { customer, attempt };
      if (action === "close") {
        const row = await db("close", context);
        if (row.status === "ok") await revoke(row);
        return response("closed");
      }
      requireValue(
        apiKey && env("KISI_READER_ENABLED") === "true" &&
          (mode === "live" || mode === "test") &&
          /^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(domain),
      );

      // Recover a missed or delayed webhook before making another decision.
      // Read the previous credential's own event set, never the whole location.
      const prior = await db("prior", context);
      if (prior.status === "ok") {
        if (!prior.closed && Number(prior.ttl_ms) > 0) return response("busy");
        if (!prior.closed) await close(prior);
        // A successful tap normally revokes both records before closing.
        // We still check for leftovers below before issuing anything new.
        else if (!prior.tapped) await revoke(prior);
        if (
          !prior.tapped &&
          Date.now() - Date.parse(String(prior.deadline)) < 48 * 3600000
        ) {
          const since = new Date(Date.parse(String(prior.start)) - 1000)
            .toISOString();
          let set = object(
            await provider("event_sets", {
              event_set: {
                interval: since + "/" + new Date().toISOString(),
                event_type: "lock.unlock",
                event_object_type: "Lock",
                event_object_id: door,
                event_place_id: place,
                event_actor_id: prior.actor,
                event_actor_type: "User",
                event_success: true,
                event_authenticated_by_type: "Login",
                event_authenticated_by_id: prior.login,
              },
            }),
          );
          for (
            let retry = 0;
            retry < 3 && set.status === "in_progress";
            retry++
          ) {
            requireValue(positive(set.id));
            await new Promise((resolve) => setTimeout(resolve, 250));
            set = object(await provider("event_sets/" + set.id));
          }
          requireValue(
            set.status === "finished" && !set.cursor &&
              Array.isArray(set.events),
          );
          for (const event of set.events) await record(object(event), prior);
        }
      } else requireValue(prior.status === "empty");

      const ticket = await db("reserve", {
        ...context,
        location,
        live: mode === "live",
      });
      if (ticket.status !== "ok") return response(String(ticket.status));
      const issued: Data = {};
      try {
        // Kisi filters groups by door. Match the group ID and its full
        // lock count, including for organization groups with no place ID.
        const [groups, lock] = await Promise.all([
          provider("groups?ids=" + group + "&lock_id=" + door + "&limit=2"),
          provider("locks/" + door),
        ]);
        requireValue(Array.isArray(groups) && groups.length === 1);
        const g = object(groups[0]);
        requireValue(
          g.id === group && (g.place_id === place || g.place_id === null) &&
            g.locks_count === 1 && g.elevator_stops_count === 0 &&
            g.login_enabled === true &&
            g.tap_to_access_restriction_enabled === true &&
            lock.id === door && lock.place_id === place &&
            lock.configured === true && lock.online === true &&
            lock.locked_down === false,
        );
        requireValue(uuid(ticket.alias));
        const email = "reader-" + ticket.alias + "@" + domain;
        // Dedicated opaque managed identity. Never look up an existing person
        // by their email, enable password sign-in, or send an invitation.
        const user = object(
          ticket.actor == null
            ? await provider("users", {
              user: {
                email,
                name: "Laundry reader",
                confirm: true,
                password_flow_enabled: false,
                send_emails: false,
                access_enabled: true,
                metadata: { reader_alias: ticket.alias },
              },
            })
            : await provider("users/" + ticket.actor),
        );
        requireValue(
          positive(user.id) && user.email === email &&
            user.organization_id === org &&
            object(user.metadata).reader_alias === ticket.alias &&
            user.password_flow_enabled === false &&
            user.access_enabled === true && user.scim_access_enabled === true &&
            user.confirmed === true,
        );
        if (ticket.actor == null) {
          requireValue(
            (await db("bind", { ...context, actor: user.id })).status === "ok",
          );
        } else requireValue(user.id === ticket.actor);

        const [rights, devices] = await Promise.all([
          provider(
            "role_assignments?assignee_type=User&assignee_id=" + user.id,
          ),
          provider("logins?user_id=" + user.id),
        ]);
        requireValue(Array.isArray(rights) && Array.isArray(devices));
        // A cancellation can close before revocation and race a late tap.
        // Clean up only recorded leftovers. Reject this attempt either way.
        if (rights.length || devices.length) {
          if (prior.closed && prior.tapped && prior.actor === user.id) {
            await revoke(prior);
          }
          await db("close", context);
          return response("unavailable", 503);
        }
        const login = object(
          await provider("logins", {
            login: {
              type: "device",
              email,
              expire: true,
              device_brand: "Clean Stream",
              device_model: "Mobile",
              os_name: platform,
            },
          }),
        );
        requireValue(
          positive(login.id) && login.type === "device" &&
            login.user_id === user.id &&
            object(login.user).email === email,
        );
        issued.login = login.id;
        const scram = object(login.scram_credentials);
        requireValue(
          typeof login.secret === "string" && login.secret &&
            typeof scram.phone_key === "string" &&
            /^[0-9a-f]+$/i.test(scram.phone_key) &&
            typeof scram.online_certificate === "string" &&
            /^[0-9a-f]+$/i.test(scram.online_certificate),
        );
        requireValue(
          await admission() === customer &&
            Date.parse(String(ticket.deadline)) > Date.now() + 1000,
        );
        const grant = object(
          await provider("role_assignments", {
            role_assignment: {
              assignee_type: "User",
              assignee_id: user.id,
              applies_to_type: "Group",
              applies_to_id: group,
              role_id: "group_basic",
              notify: false,
              valid_from: ticket.start,
              valid_until: ticket.deadline,
            },
          }),
        );
        requireValue(
          positive(grant.id) && grant.assignee_id === user.id &&
            grant.assignee_type === "User" &&
            grant.applies_to_type === "Group" && grant.applies_to_id === group,
        );
        issued.assignment = grant.id;
        requireValue(
          grant.role_id === "group_basic" &&
            Date.parse(String(grant.valid_until)) ===
              Date.parse(String(ticket.deadline)),
        );
        const saved = await db("issue", {
          ...context,
          ...issued,
          location,
          live: mode === "live",
        });
        requireValue(saved.status === "ok" && Number(saved.ttl_ms) > 0);
        return response("ready", 200, {
          ttl_ms: saved.ttl_ms,
          organization: org,
          credential: {
            id: login.id,
            secret: login.secret,
            phone_key: scram.phone_key,
            online_certificate: scram.online_certificate,
          },
        });
      } catch {
        await revoke(issued);
        await db("close", context);
        return response("unavailable", 503);
      }
    } catch {
      // Never return/log provider responses, identity data, tokens or headers.
      return response("unavailable", 503);
    }
  };
}
