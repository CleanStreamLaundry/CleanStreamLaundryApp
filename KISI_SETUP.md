# Clean Stream After Hours entry

Customers sign in only to Clean Stream. On Start Laundry they press **Open
Door** for each visit. After approval, they hold the open app against the
physical reader and wait for the reader to confirm. The button cannot actuate
a door. There is no password prompt, invitation, SSO redirect, background
access, Motion Sense or hosted cloud unlock route.

## Eligibility and duration

- The authenticated admission check must return the current eligible customer
  with accepted terms. It runs again before issuing a role. An active wallet,
  an enabled location with a verified IANA time zone and a configured, online
  door are required. The server selects one door, place, group and location.
- The first visit requires at least $20 in successful paid loyalty loads on
  the store's local calendar day. Split loads count. Promotional credit,
  prior balance, spending, pending refunds and unverified payments cannot
  satisfy the rule. Spending the funds does not reduce the qualifying total.
  The payment mode must match the environment. No charge is made for entry.
- A verified successful reader event starts five elapsed hours. A first tap
  at 11:30 p.m. allows re-entry until 4:30 a.m. the next day on a normal
  night. Midnight does not end or renew the window. Re-entry requires a new
  request each time and uses the original qualifying day. An expired visit
  cannot restart on that same qualifying day. No fixed 9 p.m. start is
  assumed. Configure any intended opening hours on the dedicated group.
- A request permits a single foreground SDK presentation for at most 30
  seconds. The provider role expires by the earlier of that deadline and
  the five-hour cutoff. An unused first request ends at local midnight.
  Leaving the screen, signing out, changing sessions or pausing cancels
  presentation. The SDK callback never starts the visit timer.
- A successful `lock.unlock` webhook is authenticated with HMAC-SHA256 over
  the raw body, checked against organization, place, door, actor and ticket
  time, and deduplicated by UUID. The previous device's event set is checked
  before a subsequent request if a webhook was missed. Event time determines
  the window. Device and role IDs are retained for cleanup, never their
  secrets. A failed provider response never triggers a second unlock.

## Accounts and API usage

Clean Stream sign-up does not create a Kisi account. On the first eligible
door request the backend creates a [managed user](https://docs.kisi.io/platform/integrate_kisi/integration_methods/user_provisioning/add_remove_users/)
with a random email alias and a generic name. Password sign-in and emails
are disabled. This record is reused and persists beyond the visit. The
short-lived role controls access. A real customer never needs the Kisi app.
Review managed-user retention and deletion before production.

A normal first or repeat request makes seven Kisi calls before presentation.
Two verify the group by door and the door's current status. One creates or
checks the managed identity. Two check for existing rights and devices.
Two issue a fresh device credential and a single-door group role. Cleanup
normally makes two more calls. Missed events and interrupted revocations
can require additional calls. Neither user count nor role count measures
how many times a customer can re-enter during a valid visit.

[Kisi rate limits](https://docs.kisi.io/platform/apis/) apply across the
admin user's logins. Each worker paces requests and retries a rate-limited
read or revocation once within a short bound. Credential and grant creation
are never automatically replayed. Separate workers still share this quota.
Measure concurrent arrival capacity before production.

## Bench test

Keep the lock disconnected. Install the signed development iPhone build
or the Android debug APK using test-mode client settings. Sign in to
Clean Stream, enable Bluetooth on iPhone or NFC on Android, and select
**Start Laundry → After Hours → Open Door**. If the first permission
prompt interrupts the request, return and tap **Open Door** again.

1. Before qualifying, expect a load prompt and no release.
2. Use Stripe test mode to complete at least $20 in paid loads that day.
   Request entry, keep the phone unlocked and hold it near the reader
   when prompted. Confirm the reader response, the five-second relay
   cycle, the signed event and one visit start.
3. Request again within five hours. Confirm a second approved tap without
   another load or a change to the original cutoff. Check cancellation and
   backgrounding separately. Revoke outstanding test access and disable
   issuance before connecting any lock.

## Local development

Use the repository's Flutter 3.38.10 toolchain, local app configuration and
Node 22.18 or later. Run the mobile setup once on each clean checkout before
building. It verifies the pinned archives and keeps binaries out of Git.

```sh
export FLUTTER_TOOL_ARGS=--old_gen_heap_size=512
scripts/kisi/setup-mobile.sh
flutter pub get --enforce-lockfile
(cd ios && pod install)
npm run test:kisi
npm run kisi:demo
flutter test --no-pub --concurrency=1 test/features/start_machine test/services/kisi test/core/router/home_wallet_retention_test.dart test/visual_review/start_beta_render_test.dart
deno check supabase/functions/kisi-access/index.ts supabase/functions/kisi-events/index.ts
flutter build apk --debug --no-pub
flutter build ios --simulator --debug --no-pub
```

Run `psql -X -v ON_ERROR_STOP=1 -f supabase/tests/kisi_reader.fixture.sql` only
in an empty disposable local PostgreSQL database. It creates synthetic
prerequisites and tests real SQL, including split loads, refunds, elapsed time
over a DST change, cancellation, account isolation and the exact cutoff.
`npm run kisi:sandbox` provides the existing loopback inventory and simulated
unlock server. The reader tests use an injected provider transport. Neither
exercises NFC, Bluetooth, real credentials or relays.

## Isolated development deployment

The [development deployment record](docs/operations.md#current-checkpoint)
tracks hosted state separately from the following setup instructions.
Keep new grants disabled until the environment is verified.

1. Confirm the authorized test environment. The observed Kisi Madison Avenue
   place is `38748` in organization `15601` with Entrance Door `77048`. Verify
   the physical reader and controller relay are assigned to that door and
   the correct Clean Stream location has `AfterHoursAvailable` enabled and
   `machine_issue_timezone` set. Do not infer a database ID from the place ID.
2. Use a dedicated group containing only that door, no elevator stops, with
   [Reader tap to access restriction](https://docs.kisi.io/dashboard/groups/restrictions/)
   enabled and app credentials allowed. Organization groups can have a
   null place ID. Verify the group matches the configured door using
   `GET /groups?ids=<group>&lock_id=<door>` and confirm the door's place
   separately. Verify offline access, cached rights, alternative unlock paths
   and wave access cannot bypass approval. Test loss of network and role
   revocation on the actual reader before allowing customers.
3. Use a dedicated [Kisi API key](https://docs.kisi.io/platform/integrate_kisi/getting_started/generate_api_keys/).
   The admin key can manage users and unlock doors across the organization.
   Obtain approval for that scope before storing it in Edge secrets as
   `KISI_API_KEY`. Configure `KISI_ORGANIZATION_ID`, `KISI_PLACE_ID`,
   `KISI_GROUP_ID`, `KISI_LOCK_ID`, `KISI_LOCATION_ID` and `KISI_PAYMENT_MODE`
   (`test` on isolated test hardware, `live` for production). Use a separate
   private `KISI_ALIAS_DOMAIN`, controlled by the organization, with no
   customer mailbox or public self-registration. Do not point test mode
   at an operational entrance.
4. On approval, apply `20261230090000_kisi_reader.sql` after the wallet,
   admission, refund provenance and location migrations. Confirm successful
   top-ups populate verified provenance. Deploy `kisi-access` and `kisi-events`
   using the checked-in function settings. Set
   `CLEANSTREAM_KISI_PUBLISHABLE_KEY_NAME` to the app publishable
   key name and `CLEANSTREAM_KISI_SECRET_KEY_NAME` to a dedicated
   `cleanstream_dev_kisi` or `cleanstream_prod_kisi` Supabase secret key name.
   These only authenticate internal requests to Supabase. The integration
   rejects default and legacy server keys. No privileged key belongs in Flutter.
5. Configure the [event webhook](https://docs.kisi.io/platform/apis/webhooks/track_unlocks/)
   to post `lock.unlock` to `/functions/v1/kisi-events` on the test project.
   Use exactly 32 high-entropy characters for the signature key matching
   `KISI_EVENT_SECRET`. Verify a real signed event and actual timestamp
   precision. Kisi sends the raw-body HMAC in the `X-Signature` header as
   `sha256=<MAC>`. The handler checks the prefix and verifies the MAC.
6. Only after isolated setup, set `KISI_READER_ENABLED=true`. With it absent,
   new requests fail closed. The backend provisions an opaque managed Kisi
   user on first approval, using a random alias, disabled password flow and
   no email. The SDK calls its device credential a
   [login](https://docs.kisi.io/platform/integrate_kisi/integration_methods/user_unlock/log_in_on_behalf_of_users/).
   No customer email, payment data or business rule is sent to Kisi. A
   [temporary group role](https://docs.kisi.io/platform/integrate_kisi/integration_methods/user_provisioning/assign_access_rights/)
   is verified before the device credential is returned. Check that the
   account supports short role windows, managed aliases and device revocation.
   Resolve any unexpected existing role, alias conflict or orphan device
   manually in the test organization. Never broaden privileges as a fallback.
7. Exercise the applicable partner checks on physical iOS and Android phones.
   Confirm Android HCE, iPhone Bluetooth permission, the SDK organization ID,
   a successful tap, a denied tap, logout, switching accounts, backgrounding,
   cancellation, offline behavior, repeated taps, expiry and webhook recovery.
   Disable new issuance and revoke outstanding roles and devices if any test
   fails. A successful phone exchange is insufficient evidence of door access.
   Keep partner testing materials private.

## References

- [Kisi Android SDK](https://github.com/kisi-inc/kisi-android-st2u-sdk-public) 0.16
- [Kisi iOS SDK](https://github.com/kisi-inc/kisi-ios-st2u-framework) 0.8.0
- [Kisi OpenAPI](https://api.kisi.io/openapi/apps.yaml)
- [Kisi integration process](https://docs.kisi.io/platform/sdks/integration_process/)
