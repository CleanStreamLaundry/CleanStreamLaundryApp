import { test } from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { readerHandler } from "../../supabase/functions/_shared/kisi_reader.ts";

const customer = crypto.randomUUID();
const attempt = crypto.randomUUID();
const alias = crypto.randomUUID();
const email = "reader-" + alias + "@readers.example.test";
const event = {
  uuid: crypto.randomUUID(),
  actor_type: "User",
  actor_id: 17,
  type: "lock.unlock",
  object_type: "Lock",
  object_id: 11,
  place_id: 12,
  success: true,
  organization_id: 13,
  created_at: new Date().toISOString(),
};
const defaults: Record<string, string> = {
  KISI_API_KEY: "synthetic-provider-key",
  KISI_EVENT_SECRET: "a".repeat(40),
  KISI_LOCATION_ID: "1",
  KISI_LOCK_ID: "11",
  KISI_PLACE_ID: "12",
  KISI_ORGANIZATION_ID: "13",
  KISI_GROUP_ID: "14",
  KISI_ALIAS_DOMAIN: "readers.example.test",
  KISI_PAYMENT_MODE: "test",
  KISI_READER_ENABLED: "true",
  SUPABASE_URL: "https://synthetic.example.test",
  SUPABASE_SERVICE_ROLE_KEY: "synthetic-legacy",
  SUPABASE_SECRET_KEYS: JSON.stringify({
    cleanstream_dev_kisi: "sb_secret_fixture",
    default: "sb_secret_defaultfixture",
  }),
  CLEANSTREAM_KISI_SECRET_KEY_NAME: "cleanstream_dev_kisi",
  SUPABASE_ANON_KEY: "synthetic-anon",
};

function fixture(options: {
  override?: Record<string, string>;
  decision?: string;
  allow?: boolean;
  off?: boolean;
  extraDoor?: boolean;
  groupPlace?: number | null;
  missingGroup?: boolean;
  wrongGroup?: boolean;
  duplicateGroup?: boolean;
  tapped?: boolean;
  rateLimit?: string;
  lockPlace?: number;
  disableApp?: boolean;
  unrestricted?: boolean;
  existing?: boolean;
  wrongUser?: boolean;
  accessChanged?: boolean;
  grantMismatch?: boolean;
  deniedAtIssue?: boolean;
  prior?: boolean;
  offline?: boolean;
} = {}) {
  const paths: string[] = [];
  const rpc: string[] = [];
  const times: number[] = [];
  const received: Record<string, unknown>[] = [];
  const grants: Record<string, unknown>[] = [];
  let checks = 0;
  const transport: typeof fetch = async (input, init) => {
    const url = new URL(String(input));
    const headers = new Headers(init?.headers);
    const payload = init?.body ? await new Request(input, init).json() : {};
    assert.equal(init?.redirect, "error");
    if (url.pathname.endsWith("/get_admission_status")) {
      checks++;
      assert.equal(headers.get("authorization"), "Bearer caller");
      assert.equal(headers.get("apikey"), "synthetic-anon");
      return Response.json({
        subject_id: customer,
        account_access: "eligible",
        next_step:
          options.allow === false || (checks > 1 && options.accessChanged)
            ? "review_terms"
            : "home",
      });
    }
    const row = {
      status: "ok",
      attempt,
      alias,
      customer,
      actor: 17,
      login: 19,
      assignment: 20,
      start: new Date(Date.now() - 1000).toISOString(),
      deadline: new Date(Date.now() + 25000).toISOString(),
      ttl_ms: 24000,
    };
    if (url.pathname.endsWith("/kisi_entry")) {
      assert.equal(headers.get("authorization"), null);
      assert.equal(headers.get("apikey"), "sb_secret_fixture");
      assert.equal(url.origin, "https://synthetic.example.test");
      const { p_action: action, p_data: data } = payload;
      rpc.push(action);
      assert.equal(data.door, 11);
      if (action !== "tap") assert.equal(data.customer, customer);
      if (action === "prior") {
        return Response.json(
          options.prior
            ? {
              ...row,
              closed: row.start,
              tapped: options.tapped ? row.start : null,
            }
            : { status: "empty" },
        );
      }
      if (action === "reserve") {
        assert.equal(data.live, false);
        assert.equal(data.location, 1);
        return Response.json(
          options.decision
            ? { status: options.decision }
            : { ...row, actor: options.prior ? row.actor : null },
        );
      }
      if (action === "tap") received.push(data);
      if (action === "issue" && options.deniedAtIssue) {
        return Response.json({ status: "expired" });
      }
      return Response.json(row);
    }
    times.push(performance.now());
    const path = init?.method + " " + url.pathname;
    const limited = path === options.rateLimit && !paths.includes(path);
    paths.push(path);
    if (limited) return new Response(null, { status: 429 });
    assert.equal(url.origin, "https://api.kisi.io");
    assert.equal(
      headers.get("authorization"),
      "KISI-LOGIN synthetic-provider-key",
    );
    if (init?.method === "DELETE") return new Response(null, { status: 204 });
    switch (url.pathname) {
      case "/groups": {
        assert.equal(url.searchParams.get("ids"), "14");
        assert.equal(url.searchParams.get("lock_id"), "11");
        const group = {
          id: options.wrongGroup ? 15 : 14,
          place_id: options.groupPlace === undefined ? 12 : options.groupPlace,
          login_enabled: !options.disableApp,
          locks_count: options.extraDoor ? 2 : 1,
          elevator_stops_count: 0,
          tap_to_access_restriction_enabled: !options.unrestricted,
        };
        if (options.missingGroup) return Response.json([]);
        return Response.json(options.duplicateGroup ? [group, group] : [group]);
      }
      case "/locks/11":
        return Response.json({
          id: 11,
          place_id: options.lockPlace ?? 12,
          online: !options.offline,
          configured: true,
          locked_down: false,
        });
      case "/users/17":
        return Response.json({
          id: 17,
          email,
          organization_id: 13,
          metadata: { reader_alias: alias },
          password_flow_enabled: false,
          access_enabled: true,
          confirmed: true,
          scim_access_enabled: true,
        });
      case "/users":
        assert.equal(payload.user.email, email);
        assert.equal(payload.user.send_emails, false);
        assert.equal(payload.user.password_flow_enabled, false);
        return Response.json({
          ...payload.user,
          id: 17,
          organization_id: 13,
          confirmed: true,
          scim_access_enabled: true,
        });
      case "/logins":
        if (init?.method === "GET") {
          return Response.json(options.existing ? [{ id: 7 }] : []);
        }
        assert.equal(payload.login.email, email);
        assert.equal(payload.login.type, "device");
        assert.equal(payload.user, undefined);
        return Response.json({
          type: "device",
          user_id: options.wrongUser ? 999 : 17,
          user: { email },
          id: 19,
          secret: "device-secret",
          scram_credentials: { phone_key: "abcd", online_certificate: "1234" },
        });
      case "/role_assignments":
        if (init?.method === "GET") return Response.json([]);
        grants.push(payload.role_assignment);
        return Response.json({
          ...payload.role_assignment,
          id: 20,
          ...(options.grantMismatch ? { valid_until: null } : {}),
        });
      case "/event_sets":
        assert.equal(payload.event_set.event_authenticated_by_id, 19);
        return Response.json({
          status: "finished",
          cursor: null,
          events: [{
            ...event,
            authenticated_by_type: "Login",
            authenticated_by_id: 19,
          }],
        });
      default:
        throw new Error("Unknown transport");
    }
  };
  const env = (name: string) =>
    options.off && name === "KISI_READER_ENABLED"
      ? undefined
      : options.override?.[name] ?? defaults[name];
  const access = readerHandler(false, env, transport);
  const webhook = readerHandler(true, env, transport);
  const request = (action = "request") =>
    access(
      new Request("https://example.test", {
        method: "POST",
        headers: { Authorization: "Bearer caller" },
        body: JSON.stringify({
          attempt,
          platform: "android",
          action,
          door: 999,
          customer: "wrong",
          actor: 999,
        }),
      }),
    );
  const submit = (payload: unknown, invalid = false, prefix = "sha256=") => {
    const body = JSON.stringify(payload);
    const signature = createHmac("sha256", defaults.KISI_EVENT_SECRET).update(
      body,
    ).digest("hex");
    return webhook(
      new Request("https://example.test", {
        method: "POST",
        headers: { "X-Signature": prefix + signature },
        body: invalid ? body + " " : body,
      }),
    );
  };
  return { paths, rpc, request, submit, grants, received, times };
}

test("the server fixes the door and user and only releases a reader credential", async () => {
  const f = fixture();
  const response = await f.request();
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), {
    status: "ready",
    ttl_ms: 24000,
    organization: 13,
    credential: {
      id: 19,
      secret: "device-secret",
      phone_key: "abcd",
      online_certificate: "1234",
    },
  });
  assert.equal(f.grants.length, 1);
  const role = f.grants[0];
  assert.equal(role.applies_to_id, 14);
  assert.equal(role.assignee_id, 17);
  assert.equal(role.role_id, "group_basic");
  assert.equal(role.notify, false);
  assert.ok(
    Date.parse(String(role.valid_until)) -
        Date.parse(String(role.valid_from)) <= 30000,
  );
  assert.deepEqual(f.rpc, ["prior", "reserve", "bind", "issue"]);
  assert.ok(!f.paths.some((p) => p.includes("unlock")));
});

test("a clean re-entry checks the device and role without duplicate deletes", async () => {
  const f = fixture({ prior: true, tapped: true });
  assert.equal((await f.request()).status, 200);
  assert.deepEqual(f.paths, [
    "GET /groups",
    "GET /locks/11",
    "GET /users/17",
    "GET /role_assignments",
    "GET /logins",
    "POST /logins",
    "POST /role_assignments",
  ]);
  assert.ok(f.times[5] - f.times[0] >= 1000);
  assert.equal(f.grants.length, 1);
  const leftover = fixture({ prior: true, tapped: true, existing: true });
  assert.equal((await leftover.request()).status, 503);
  assert.deepEqual(leftover.paths.slice(-2), [
    "DELETE /role_assignments/20",
    "DELETE /logins/19",
  ]);
  assert.equal(leftover.grants.length, 0);
});

test("rate limits retry a read once but never replay a credential write", async () => {
  const read = fixture({ rateLimit: "GET /groups" });
  assert.equal((await read.request()).status, 200);
  assert.equal(read.paths.filter((p) => p === "GET /groups").length, 2);
  assert.equal(read.grants.length, 1);
  const create = fixture({ rateLimit: "POST /logins" });
  assert.equal((await create.request()).status, 503);
  assert.equal(create.paths.filter((p) => p === "POST /logins").length, 1);
  assert.equal(create.grants.length, 0);
});

test("organization group requires exactly one tap-only door at the configured place", async () => {
  const f = fixture({ groupPlace: null });
  const approved = await f.request();
  assert.equal((await approved.json()).status, "ready");
  assert.equal(f.grants.length, 1);
  for (
    const options of [
      { groupPlace: 99 },
      { missingGroup: true },
      { groupPlace: null, duplicateGroup: true },
      { groupPlace: null, wrongGroup: true },
      { groupPlace: null, lockPlace: 99 },
      { groupPlace: null, extraDoor: true },
      { groupPlace: null, unrestricted: true },
      { groupPlace: null, disableApp: true },
    ]
  ) {
    const rejected = fixture(options);
    assert.equal((await rejected.request()).status, 503);
    assert.ok(rejected.paths.every((path) => path.startsWith("GET ")));
    assert.equal(rejected.grants.length, 0);
  }
});

test("disabled, restricted and ineligible requests never provision a credential", async () => {
  for (
    const options of [{ off: true }, { allow: false }, { decision: "busy" }, {
      decision: "load",
    }, { decision: "ended" }]
  ) {
    const f = fixture(options);
    const response = await f.request();
    assert.deepEqual(f.paths, []);
    assert.notEqual((await response.json()).status, "ready");
  }
});

test("unsafe door, wrong identity and old devices fail closed", async () => {
  for (
    const options of [
      { extraDoor: true },
      { unrestricted: true },
      { offline: true },
      { existing: true },
      { wrongUser: true },
    ]
  ) {
    const f = fixture(options);
    const response = await f.request();
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { status: "unavailable" });
    assert.equal(f.grants.length, 0);
  }
});

test("eligibility loss, invalid expiry or a cancellation during provisioning revoke grants", async () => {
  for (
    const options of [{ accessChanged: true }, { grantMismatch: true }, {
      deniedAtIssue: true,
    }]
  ) {
    const f = fixture(options);
    assert.equal((await f.request()).status, 503);
    assert.ok(f.paths.includes("DELETE /logins/19"));
    if (!options.accessChanged) {
      assert.ok(f.paths.includes("DELETE /role_assignments/20"));
    } else assert.equal(f.grants.length, 0);
  }
});

test("closing a request revokes only its recorded role and device", async () => {
  const f = fixture();
  assert.equal((await f.request("close")).status, 200);
  assert.deepEqual(f.paths, [
    "DELETE /role_assignments/20",
    "DELETE /logins/19",
  ]);
});

test("invalid signature, unrelated events and failures never start the clock", async () => {
  const f = fixture();
  assert.equal((await f.submit(event, true)).status, 401);
  assert.equal((await f.submit(event, false, "sha1=")).status, 401);
  assert.equal((await f.submit(event, false, "")).status, 401);
  for (
    const override of [
      { type: "login.create" },
      { success: false },
      { actor_type: "GroupLink" },
      { object_id: 2 },
      { organization_id: 5 },
      { place_id: 7 },
      { authenticated_by_type: "Card" },
      { created_at: "invalid" },
    ]
  ) {
    await f.submit({ ...event, ...override });
  }
  assert.deepEqual(f.rpc, []);
  assert.equal((await f.submit(event)).status, 200);
  assert.deepEqual(f.rpc, ["tap", "close"]);
  assert.equal(f.received[0].time, event.created_at);
  assert.equal(f.received[0].event, event.uuid);
  assert.ok(f.paths.includes("DELETE /role_assignments/20"));
});

test("reconcile a lost webhook against the previous login before deciding re-entry", async () => {
  const f = fixture({ prior: true, decision: "ended" });
  assert.equal((await (await f.request()).json()).status, "ended");
  assert.ok(f.rpc.indexOf("tap") < f.rpc.indexOf("reserve"));
  assert.equal(f.received[0].login, 19);
  assert.equal(f.grants.length, 0);
});

test("no default Supabase key and no database credential in provider calls", async () => {
  for (
    const override of [
      { CLEANSTREAM_KISI_SECRET_KEY_NAME: "default" },
      { CLEANSTREAM_KISI_SECRET_KEY_NAME: "" },
      { KISI_API_KEY: "sb_secret_fixture" },
      { KISI_API_KEY: "synthetic-legacy" },
      { KISI_API_KEY: "" },
    ]
  ) {
    const f = fixture({ override });
    assert.equal((await f.request()).status, 503);
    assert.deepEqual(f.paths, []);
  }
});
