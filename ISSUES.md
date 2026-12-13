# Open issues — to resolve later

Everything deferred, blocked or unverified, in one place. Updated at every phase.
Claude adds new items as they come up and marks them resolved (with date and how) — items are
never silently deleted. Secrets themselves are **never** written here or in chat.

**Owner:** 👤 = you (needs your account, credentials or decision) · 🤖 = Claude · 🤝 = both
**Status:** 🔴 blocking a feature · 🟡 open · ✅ resolved

_Last updated: 2026-10-15 (backend live). Release order: docs/release-readiness.md §3._

## A. Credentials and accounts (👤 owner actions)

| # | Item | Needed for | How (safe way) | Status |
|---|---|---|---|---|
| A1 | **Supabase project URL + anon/publishable key** | Real sign-up/sign-in, groups, photos on devices | Create project at supabase.com → Settings → API. Send only URL + anon key (client-safe). Put them in `.env` locally and as GitHub repo **variables** `SUPABASE_URL`, `SUPABASE_ANON_KEY` for CI APKs | ✅ 2026-10-15 (project `yvompyeqlhjzhrogodqp`; `.env` + GitHub variables set) |
| A2 | Supabase **service-role key** | Cleanup worker, purchase verification (server only) | Never share in chat or commit. It is injected automatically into Edge Functions; for the cron job store it with `vault.create_secret` in the SQL editor | ✅ not needed: functions get it automatically; cron uses the Vault cron secret (migration 5) |
| A3 | Supabase **database password / CLI login** | Applying migrations to the hosted project | Run yourself: `npx supabase@2.120.0 login`, `link --project-ref <ref>`, `db push` | ✅ 2026-10-15 (owner logged in + linked the CLI) |
| A4 | Supabase Auth redirect URL | Email confirmation / password reset links opening the app | Dashboard → Authentication → URL Configuration → add `com.closerapp.closer://auth-callback` | ✅ 2026-10-15 (owner added the redirect URL) |
| A5 | Claude GitHub App install | `@claude` from GitHub with laptop off | https://github.com/apps/claude → select `closer` | 🟡 |
| A6 | `CLAUDE_CODE_OAUTH_TOKEN` repo secret | `@claude` workflow | `claude setup-token` on the laptop → GitHub repo Settings → Secrets → Actions | 🟡 |
| A7 | Google and Apple login credentials | Login buttons (owner decision 2026-11-01: Google on Android and iPhone, Apple on iPhone) | **Google:** Google Cloud → OAuth consent screen + OAuth client (type Web), redirect `https://yvompyeqlhjzhrogodqp.supabase.co/auth/v1/callback`; put client id/secret in Supabase Auth → Google. **Apple (after A8):** Services ID + key, into Supabase Auth → Apple. Then set `GOOGLE_AUTH_ENABLED=true` (GitHub variables, Codemagic, `.env`) and `APPLE_AUTH_ENABLED=true` (Codemagic only). Turn a flag on only after its provider works | 🟡 |
| A8 | Apple Developer + Google Play Console accounts | Store products, sandbox purchases, iOS builds, TestFlight | Owner signs up (paid accounts) | 🟡 (needed by Phase 5/6) |
| A9 | RevenueCat project + store product **`keeploom_memories_year`** (Apple: *non-renewing subscription*; Google Play: one-time consumable product), $5 / year, ₹449 in India | Real purchases | Create the product in Play Console + App Store Connect and in RevenueCat. Public SDK keys → dart-defines `REVENUECAT_ANDROID_KEY` / `REVENUECAT_IOS_KEY`; server secrets `REVENUECAT_SECRET_KEY`, `REVENUECAT_WEBHOOK_AUTH` | 🔴 purchases (product changed 2026-10-20 from the old `closer_memories_group` consumable) |
| A10 | Firebase project (FCM) | Push notifications | Add Android app and iOS app. Client values → dart-defines `FIREBASE_API_KEY`, `FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID`, `FIREBASE_ANDROID_APP_ID`, `FIREBASE_IOS_APP_ID` (repo variables; no config files are committed). A service-account JSON with the FCM role → Supabase secret `FCM_SERVICE_ACCOUNT` | ✅ 2026-10-17 (Firebase project `closer-b94f1`; client config in `.env` + GitHub variables; `FCM_SERVICE_ACCOUNT` set from a local git-ignored file) — re-register for the new app id, see A15 |
| A13 | APNs auth key (.p8) uploaded to Firebase | Push on iPhone | Apple Developer → Keys → APNs; upload in Firebase → Cloud Messaging. Never commit the .p8 | 🔴 iOS push |
| A14 | iOS identifiers with App Group + Push capability | iOS widget data sharing, push | Register `com.closerapp.closer` and `com.closerapp.closer.CloserWidget`, both with App Group `group.com.closerapp.closer`; Push Notifications on the app. Used by Codemagic signing (A11) | 🟡 (Phase 6) |
| A15 | Firebase apps for the new id `com.keeploom.app` (2026-11-01) | Push notifications (FCM rejects tokens for an unregistered package) | Firebase console → project `closer-b94f1` → Add app: Android `com.keeploom.app` (SHA-1 not needed for push), iOS `com.keeploom.app`. Put the new app ids in `FIREBASE_ANDROID_APP_ID` / `FIREBASE_IOS_APP_ID` (`.env`, GitHub variables, Codemagic). The old `com.closerapp.closer` apps can be removed afterwards. Server secret `FCM_SERVICE_ACCOUNT` stays the same | ✅ 2026-11-01 apps registered; ids in `.env` and GitHub variables. Add `FIREBASE_IOS_APP_ID` to Codemagic when it is set up. Push on the new id not yet tested on a device (C10) |
| A16 | Website for the public pages and invite links | Privacy / terms / support / account-deletion URLs for the stores | docs/website.md: connect the repo in Cloudflare Pages (free; Vercel Hobby is non-commercial only), set `SUPPORT_EMAIL`, deploy, then set `INVITE_LINK_BASE` | 🟡 👤 |
| A11 | Codemagic account + App Store Connect API key | Signed iOS builds / TestFlight (`codemagic.yaml`) | Connect the repo in Codemagic; add the ASC key as integration **"Closer ASC"**; env groups `closer_signing` (`CERTIFICATE_PRIVATE_KEY`) and `closer_client` (client config + `APP_STORE_APPLE_ID`). Never in the repo | 🔴 iOS release |
| A12 | Android release keystore | Signed AAB/APK (`release.yml`) | Generate with `keytool` on your computer (docs/build-and-release.md). Put `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` in the GitHub **`release` environment** secrets. Back the key up in a password manager; enable Play App Signing | 🔴 Android release |

## B. Setup steps on the hosted backend (after A1–A3)

| # | Item | Details | Status |
|---|---|---|---|
| B1 | Apply migrations | `npx supabase@2.120.0 db push` (4 migrations so far) | ✅ 2026-10-15 (5 migrations); 2026-10-30 verified all 8 applied on the hosted project (`migration list --linked`) |
| B2 | Deploy Edge Functions | `npx supabase@2.120.0 functions deploy` for `cleanup-storage`, `delete-account`, `dispatch-push`, `verify-purchase`, and `revenuecat-webhook --no-verify-jwt` | ✅ 2026-10-15 (all 5 deployed; cleanup/dispatch/webhook without gateway JWT check) |
| B3 | Schedule cleanup every 10 min | Enable `pg_cron` + `pg_net`, then the SQL in `docs/purchases-and-retention.md` | ✅ 2026-10-15 (`closer-storage-cleanup` every 10 min; test call 200) |
| B5 | Schedule push dispatch (every minute) + milestone reminders (daily) | SQL in `docs/notifications.md` (`pg_cron` + `pg_net`, Vault secret) | ✅ 2026-10-17 (push dispatch every minute + daily reminders) |
| B6 | Enable Realtime for the app tables | The migration adds them to `supabase_realtime`; check Dashboard → Database → Publications after `db push` | ✅ 2026-10-15 (photos, milestones, notifications, group_members in `supabase_realtime`) |
| B7 | Review Supabase Auth settings | Dashboard → Authentication: keep email confirmation on, enable leaked-password protection, check rate limits and the minimum password length (8), set the site URL | 🟡 |
| B8 | Apply the yearly-pass migration and redeploy purchase functions | After merging `launch/yearly-memories`: `npx supabase@2.120.0 db push` (migration 8), then `functions deploy verify-purchase` and `functions deploy revenuecat-webhook --no-verify-jwt` (new default product id) | ✅ 2026-10-30 (migration 8 already live; `verify-purchase` and `revenuecat-webhook` redeployed from `main`; no `MEMORIES_PRODUCT_ID` override set, so `keeploom_memories_year` is used) |
| B9 | Allow the new sign-in redirect | Supabase dashboard → Authentication → URL Configuration → Redirect URLs: add `com.keeploom.app://auth-callback` (keep the old one until no old builds are in use). Without it, email confirmation and password-reset links won't return to the app | 🟡 👤 |
| B4 | Verify live flows once connected | Sign-up + email confirm, create/join group, upload photo, retention on the 11th photo, cleanup deletes files, milestones, notifications, avatar upload, account deletion | 🟡 🤝 |

## C. Unverified features (built and tested in code, not yet proven in the real world)

| # | Item | Blocked by | Status |
|---|---|---|---|
| C1 | Email confirmation / password reset deep links open the app | A1, A4, a device | 🟡 |
| C2 | Invite link `com.closerapp.closer://invite?t=…` opens the app on a phone | Physical device | 🟡 |
| C3 | Camera/gallery + compression on a **physical** Android phone | Your phone (emulator already OK) | 🟡 |
| C4 | Anything on iOS at runtime (camera permissions, links); the unsigned build compiles in CI since Phase 5 | Hosted macOS signing (Phase 6), A8 | 🟡 |
| C5 | Backend tests on the laptop | Docker Desktop did not start; tests run in GitHub Actions only. Owner plans to use Docker locally (2026-11-01): once it runs, `npx supabase@2.120.0 start` + `db test` | 🟡 |
| C6 | `@claude` GitHub workflow and phone cloud sessions end-to-end | A5, A6 | 🟡 |
| C7 | Account deletion against a real Supabase Auth project (Edge Function + cascades) | A1–A3, B2 | 🟡 |
| C8 | Avatar upload and signed URLs on a real project | A1–A3 | 🟡 |
| C9 | iOS widget on an iPhone: picker (AppIntent), App Group data, tap opens the group | A8, A14, device | 🟡 |
| C10 | Push delivery on Android + iOS, tap opens the group, background widget refresh, invalid-token cleanup against real FCM | A1–A3, A10, A13, B2, B5, devices | 🟡 Android verified 2026-10-17 (emulator ↔ OnePlus phone: delivery, pop-up, tap opens group, background widget refresh ~30 s); iOS pending (A13) |
| C11 | Android widget on a physical phone and other launchers (Samsung, Xiaomi pin dialog / configure step) | Your phone | 🟡 OnePlus (OxygenOS) launcher verified 2026-10-17; Samsung/Xiaomi not yet |
| C12 | Sandbox purchase end to end: buy → verify-purchase → Premium for all members; pending; cancel; refund → 30-day grace; restore on a new phone | A1–A3, A8, A9, B2 | 🟡 |
| C13 | Realtime updates between two signed-in devices | A1–A3, B6 | 🟡 |
| C14 | Performance on a low-end Android phone (scroll jank, startup, memory with large journals) | Physical device, profile build | 🟡 |
| C15 | Screen reader pass (TalkBack + VoiceOver) on the main flows | Devices | 🟡 |
| C16 | Signed release workflow + Codemagic TestFlight upload actually run | A11, A12, A14 | 🟡 |

## D. Product decisions still open (👤)

| # | Decision | Options / notes | Status |
|---|---|---|---|
| D1 | How to charge the $2 Basic price | Paid app vs one-time unlock | ✅ 2026-10-20: the app is free; Keeploom Memories is the only charge (owner) |
| D2 | Final prices per region | Configure in the stores; app shows store prices | ✅ 2026-10-20: $5 / year per group, ₹449 / year in India (owner). Set these price points when creating the product (A9) |
| D3 | Repository visibility | Repo is **public**; consider making it private | 🟡 |
| D4 | Bundle id / domain | Was the placeholder `com.closerapp.closer` | ✅ 2026-11-01: app id is now `com.keeploom.app` (owner). No domain for now (owner): invites keep the `com.keeploom.app://` link plus the invite code; https App Links / Universal Links wait until a domain is bought |
| D5 | Legal documents | Full privacy policy, terms and help page now in the app (`assets/legal/`) and on the Vercel site (docs/website.md) | 🟡 2026-11-01: written in plain language from how the app actually works; owner to read them, and ideally have them checked by a lawyer, before release |
| D6 | Support email | Shown on the in-app Help / Privacy / Terms pages and the website; both stores require a contact email. Any mailbox works (no domain needed) → `SUPPORT_EMAIL` in `.env`, GitHub variables, Codemagic and Vercel | 🟡 👤 |
| D7 | Google/Apple button branding | Monochrome marks used; check provider brand rules before enabling | 🟡 now needed: both logins go live |
| D8 | Apple review risk: a consumable that unlocks a permanent per-group feature (guideline 3.1.1) | Explain in the App Review notes | ✅ 2026-10-20: now a one-year pass sold as an Apple non-renewing subscription (time-limited, repeatable) — mention it in the review notes |
| D9 | Store listing content: screenshots, description, Data safety / privacy labels, content rating, demo account for review | Owner fills these in the consoles (checklist in release-readiness.md) | 🟡 |
| D10 | Keeploom name check: trademark / app-store name availability | Owner decision 👤 | 🟡 bundle id part done 2026-11-01 (`com.keeploom.app`, see D4); name availability still to check |

## E. Technical follow-ups (🤖, scheduled)

| # | Item | Planned phase | Status |
|---|---|---|---|
| E1 | Byte-level upload progress (currently step-based) | Later / optional | 🟡 |
| E11 | Old remote branches `phase-1..4/*` (already merged via PR #5): delete? | Owner decision 👤 | 🟡 |
| E14 | Dependabot #17: firebase_core 5 / firebase_messaging major update deprecates `getToken`, `onTokenRefresh`, `deleteToken` (use `register()` / `onRegistered` / `unregister()`). Migrate `push_service.dart`, then re-check push on a real phone | After launch-critical work; needs a device test | 🟡 — 2026-11-29: updated to firebase_core 5 / messaging 17 on launch/test-release; still uses the deprecated FCM token calls because dispatch-push sends to FCM tokens, not installation IDs. Move both together later |
| E13 | Push reminder before a yearly pass ends (e.g. 14 days and 1 day before) and when the grace period is about to end | Before launch, after A9 | 🟡 |
| E12 | Android emulator `Pixel_8_API_34` is almost full (~0.9 GB free); full debug APK no longer installs, so use `--split-per-abi` | Any time | 🟡 |
| E15 | A pass that ended led to automatic deletion of every photo above 10 on the next upload. **Owner decision 2026-11-23:** 30 days with in-app warnings, then nothing is deleted automatically; uploads pause at 10; refunded passes follow the same rule; deletion only after the app owner (not the group owner) approves it; after approval the group becomes a normal unpaid group | Implemented on `launch/lapsed-pass-approval` (migration 9, warnings, legal copy). Still to build: the approval interface; until then nothing is deleted | 🟡 ⚠️ implemented; not live until merged, and not tested on a device |
| E16 | Safety tools for user content (Apple 1.2, Google Play UGC) | **Report photo built** on `launch/report-photo` (migration 10, docs/moderation.md). Still open: blocking a person and reporting a person (both stores expect them; owner to decide), email alert to the owner (needs Brevo) | 🟡 ⚠️ report implemented; not live until merged, not tested on a device |
| E19 | Invite links that work when tapped in chat apps | Built on `launch/invite-links-copy`: `https://<site>/invite#t=…` page opens the app (checked on an Android emulator). **To turn on:** deploy the site (A16, now Cloudflare Pages: docs/website.md) and set `INVITE_LINK_BASE`. One-tap App Links / Universal Links wait for A12 and A8 | 🟡 ⚠️ built; needs the website; not tested in WhatsApp or on iPhone |
| E26 | A removed member could rejoin with an old invite | Fixed on `launch/signout-rejoin` (migration 12): their invites are cancelled; only a new owner invite lets them back | 🟡 ⚠️ fixed in code; not live until merged |
| E25 | Notifications kept arriving after sign-out | Fixed on `launch/signout-rejoin`: push is unregistered before the session ends, and the token is deleted even after a restart | 🟡 ⚠️ fixed in code; not live until merged; not tested on a phone |
| E27 | Storage abuse limits | Built on `launch/storage-limits` (migration 11): 10 MB files, 2 MB thumbnails, 10 unfinished uploads expiring after 1 hour, 300 uploads/day, 10 groups created and 30 in total (owner), 3 profile-photo files with daily orphan cleanup, daily storage log (alert above 800 MB) | 🟡 ⚠️ built; not live until merged; no email alert until Brevo |
| E41 | Security: the password box reports the typed password in plain text to Android accessibility (seen as a labelled button on both phones), even while hidden | Device test 2026-11-30 | ✅ 2026-11-30 not a bug: the password was shown because Show was tapped; hidden passwords are not exposed |
| E42 | Open group doesn't refresh when you come back to the app (push arrived, feed stale until pull-to-refresh); pull-to-refresh inside a group doesn't reload name, role or members; removed member keeps seeing the group until home refresh | Device test 2026-11-30 | ✅ 2026-11-30 fixed (launch/device-fixes): refresh on resume, group pull-to-refresh reloads name/role/members, live rename and role signals, private removal signal (migration 16) |
| E43 | Sign-up: after "I've confirmed" the app returns to Sign in with an empty email | Device test 2026-11-30 | ✅ 2026-11-30 fixed: Sign in opens with the email filled in |
| E44 | Share from the bottom "+" with one group: group not preselected; error only after tapping Share | Device test 2026-11-30 | ✅ 2026-11-30 fixed: the only group is ticked |
| E45 | Home "Kept this week" labels after-midnight photos "Yesterday" (UTC date, not local); group screen says Today | Device test 2026-11-30 | ✅ 2026-11-30 fixed: local day |
| E46 | Welcome screen on 1080×2400 with 3-button nav: "I already have an account" below the fold, page dots overlap the subtitle | Device test 2026-11-30 | ✅ 2026-11-30 fixed: footer space scales with text size |
| E47 | Privacy policy and terms still say "Last updated 23 November 2026" after the Crashlytics/backup changes | Device test 2026-11-30 | ✅ 2026-11-30 fixed: privacy date 30 November (terms unchanged) |
| E48 | Small: no app version in Settings; one push per photo for a multi-photo share; widget asks to choose a group even when there is only one; group owner can't report someone else's moment; "Join Group" button missing from the accessibility tree; couple card still says "You and <partner>" after the partner left; "Expires in 6 days" for a 7-day invite; "for all 1 member"; "2 members" shown twice in a friends group header; Title Case on "Sign Up"/"Join Group" | Device test 2026-11-30 | ✅ 2026-11-30 fixed: version in Settings, one push per share, widget picks the only group (Android and iOS), owner can report moments, buttons are their own accessibility nodes, partner name refreshes, rounded expiry, delete wording, single member count read once, sentence-case buttons |
| E49 | Love notes (couples): partner's latest note on the lock screen. Check on devices: Android pinned note when the app is closed (some phones' battery savers stop background work), iPhone lock-screen widget (needs the Apple account to install) | Built 2026-12-13 on launch/love-notes | 🟡 device test |

## Resolved

| # | Item | Resolved | How |
|---|---|---|---|
| R1 | GitHub repository created and connected | 2026-10-14 | `AMAN-GUPTA29/closer` |
| R2 | Windows Gradle "loopback connection" build failure | 2026-10-14 | Short TEMP dir; documented in `docs/build-and-release.md` |
| R3 | Kotlin incremental cache failure across drives | 2026-10-14 | `kotlin.incremental=false` |
| R4 | `phosphor_flutter` incompatible with Flutter 3.47 | 2026-10-14 | Switched to Lucide icons |
| R5 | Remote Control for this desktop session | 2026-10-14 | Turned on; session reachable from the Claude app while the laptop is awake |
| R6 | Choose a specific group cover photo (was E2) | 2026-10-14 | Phase 4: `set_group_cover` + Group settings |
| R7 | Deleted photos must not break milestone references, spec §13.14 (was E3) | 2026-10-14 | Phase 4 trigger + pgTAP and Flutter tests |
| R8 | Floating "+" button overlapped "Create a special moment" | 2026-10-14 | Found on emulator; button now only on the Journal tab |
| R9 | Upcoming-milestone reminders (was E8) | 2026-10-14 | Phase 5: `enqueue_milestone_reminders` + daily job (B5) |
| R10 | Realtime refresh (was E9) | 2026-10-14 | Phase 5: `AppSync` + Supabase Realtime + refresh on resume |
| R11 | Purchase verification, webhook, restore (was E4) | 2026-10-14 | Phase 5: `verify-purchase`, `revenuecat-webhook`, unassigned purchases (live test = C12) |
| R12 | Native widgets, push (was E5) | 2026-10-14 | Phase 5 (device verification = C9–C11) |
| R13 | Stacked PRs not reaching `main` (was E7) | 2026-10-14 | Combined PR #5 merged by the owner; phase PRs now target `main` |
| R14 | Widget tap ignored Preview group ids | 2026-10-14 | Found on emulator; link parser accepts safe short ids |
| R15 | iOS CI "Multiple commands produce .appex" | 2026-10-14 | Widget target `PRODUCT_NAME` set; embed phase before Thin Binary |
| R16 | Release signing, Codemagic iOS, TestFlight config, hardening (was E6) | 2026-10-14 | Phase 6: `release.yml`, `codemagic.yaml`, security review (running them = C16) |
| R17 | Production push entitlement + widget extension for signed iOS builds (was E10) | 2026-10-14 | `codemagic.yaml` switches `aps-environment` and runs the extension script |
| R18 | Large text clipped group actions/onboarding; 44 dp header buttons; danger red below AA | 2026-10-14 | Found by the new accessibility tests; fixed |
| R19 | Widget covers re-downloaded on every group change | 2026-10-14 | Phase 6 performance review: cached by thumbnail path |
| R20 | Android backups could copy the signed-in session | 2026-10-14 | `allowBackup=false` + data-extraction rules |
| R21 | Cron could not call functions with new non-JWT `sb_secret_` keys | 2026-10-15 | Migration 5: Vault-generated cron secret + `check_cron_secret()`; also closes the dispatch-push trigger risk |
| R22 | Background widget refresh did nothing (MainActivity channel missing in the push isolate) | 2026-10-17 | Fall back to home_widget's update broadcast; verified on phone |
| R23 | Notification icon blank circle, no pop-up | 2026-10-17 | `ic_stat_closer` heart + high-importance `closer_moments` channel |
