# Google Calendar access from a native Mac app

Research for issue #4. Checked against Google's documentation on 2026-11-24.

## Answer

Create a Google Cloud project in **Personal mode** and give it a **Desktop app** OAuth client. Have the app run the authorisation-code flow with **PKCE** in the user's browser, with a **loopback** redirect (`http://127.0.0.1:<port>`). Request one scope, **`https://www.googleapis.com/auth/calendar.app.created`**, which lets Cairn create its own secondary calendar and manage the events in it, and nothing else. Keep the refresh token in the **Keychain**. To catch events the user moves or deletes, run **incremental sync with `syncToken`** when the app launches, when it becomes active, and on a timer. **Push notifications don't fit**, because they need a public HTTPS server.

The main blocker is who will use the app. Personal mode works for **one Google Account only**, the one that created the project. If anyone else will use Cairn through TestFlight, the project has to be External:
- In **Testing** status it is capped at 100 users, shows the unverified-app screen, and its refresh tokens expire after **7 days**.
- In **Production** it needs sensitive-scope verification: a public home page, a privacy policy on a verified domain, a demo video, and up to 10 days of review.

## 1. OAuth for an installed Mac app

| Fact | Source |
|---|---|
| macOS apps should use the **Desktop app** client type with a loopback redirect. The doc lists "macOS, Linux, and Windows desktop apps" for loopback. | [OAuth 2.0 for iOS & Desktop Apps](https://developers.google.com/identity/protocols/oauth2/native-app) |
| The loopback redirect (`http://127.0.0.1:port` or `http://[::1]:port`) is deprecated only for the Android, Chrome app and iOS client types, so it still works for Desktop clients. | same |
| "Always use PKCE (Proof Key for Code Exchange) when requesting authorization codes." | same |
| Desktop apps are public clients and "cannot keep secrets confidential". `client_secret` is marked optional on code exchange and refresh. Whatever secret Google issues will ship inside the app binary, so treat it as public. | same |
| The doc says custom URI schemes are "no longer supported due to the risk of app impersonation". A later warning on the same page limits this to Android and Chrome apps, so the doc contradicts itself. Using loopback avoids the question. | same |
| Copy/paste (OOB) is no longer supported. Embedded web views such as `WKWebView` are disallowed. | same |
| Endpoints: authorisation `https://accounts.google.com/o/oauth2/v2/auth`, token `https://oauth2.googleapis.com/token`, revocation `https://oauth2.googleapis.com/revoke`. | same |
| "Refresh tokens are always returned for installed applications." Incremental authorisation is not supported for installed apps, so request every scope up front. DPoP is optional but recommended. | same |

To implement the loopback flow:
1. Bind a listener on `127.0.0.1` with an ephemeral port.
2. Open the authorisation URL with `NSWorkspace.open`, or with `ASWebAuthenticationSession`, which is the system browser and not an embedded web view.
3. Read `code` from the redirect and exchange it together with the `code_verifier`.

The App Sandbox needs the `com.apple.security.network.server` entitlement for the listener.

## 2. Verification rules for a personal app

| Fact | Source |
|---|---|
| **Personal mode**: "If you are the only user of your app, you can create your project and OAuth client in Personal mode." Authorisation is limited "exclusively to the single Google Account that created the application". Any other account gets `client_user_mismatch`. | [When is verification not needed](https://support.google.com/cloud/answer/13464323), [Manage app audience](https://support.google.com/cloud/answer/15549945) |
| Personal apps "do not require OAuth app verification", show no unverified-app screen, and "are not subject to the OAuth user cap or 7-day test user token expiration". | same |
| Personal mode is a one-time choice. You can't convert a Personal project to External or Internal later, or the reverse. | same |
| **Testing** status: apps are not subject to verification but show the unverified-app screen, are capped at 100 users, and get "a refresh token expiring in 7 days" unless they request only name, email and profile scopes. | [13464323](https://support.google.com/cloud/answer/13464323), [Using OAuth 2.0](https://developers.google.com/identity/protocols/oauth2) |
| **Production plus sensitive scopes**: verification requires a public home page, a privacy policy on the same domain, domain ownership verified in Search Console, an unlisted YouTube demo video showing the consent screen with the client ID, a justification for each scope, and up to 10 days of review. | [Sensitive scope verification](https://developers.google.com/identity/protocols/oauth2/production-readiness/sensitive-scope-verification) |
| Google's example of a sensitive scope is reading events stored in Google Calendar. | same |

**Unconfirmed:** I found no public page that classifies `calendar.app.created` as non-sensitive, sensitive or restricted. Cloud Console shows the classification when you add the scope to the project's Data Access page. Assume it is sensitive. In Personal mode the classification doesn't matter.

## 3. Narrowest scopes

| Scope | What it allows | Fit for Cairn |
|---|---|---|
| `calendar.app.created` | "Make secondary Google calendars, and see, create, change, and delete events on them." | **Use this.** It covers everything Cairn needs, and only on calendars Cairn created. |
| `calendar.events.owned` | See, create, change and delete events on every calendar the user owns. | Too broad, and it can't create calendars. |
| `calendar.calendars` | Change properties of any accessible calendar and create secondary calendars. | Too broad. |
| `calendar.events` / `calendar` | All events or all calendars. | Too broad. Avoid. |

Source: [Calendar API scopes](https://developers.google.com/workspace/calendar/api/auth). The method references confirm that `calendar.app.created` is accepted by [`calendars.insert`](https://developers.google.com/workspace/calendar/api/v3/reference/calendars/insert), [`events.list`](https://developers.google.com/workspace/calendar/api/v3/reference/events/list) and [`events.watch`](https://developers.google.com/workspace/calendar/api/v3/reference/events/watch). Google says to choose "the most narrowly focused scope possible", and reviewers may push for narrower scopes during verification.

One consequence: Cairn can't read the user's other calendars, for example to avoid clashes. That would need a free/busy or read-only scope, which is a separate decision.

## 4. Refresh-token storage in the Keychain

- Save the refresh token as a `kSecClassGenericPassword` item with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, so it can run in the background and never syncs off the Mac. Keep the access token, which lasts about an hour, in memory only.
- Size limits: refresh tokens up to 512 bytes, access tokens up to 2048. Google can change sizes within those limits, so don't use fixed-size storage. ([Using OAuth 2.0](https://developers.google.com/identity/protocols/oauth2))
- A refresh token stops working when:
  - the user revokes access
  - it goes unused for **six months**
  - the account passes **100 live refresh tokens per client ID**, which silently invalidates the oldest
  - in Testing status, 7 days pass

  Treat `invalid_grant` as "sign in again" and handle it without crashing. (same)
- If you use the Google Sign-In SDK, a macOS app must put `$(AppIdentifierPrefix)$(CFBundleIdentifier)` first in its keychain access groups. The SDK uses that group and "removes keychain items upon fresh install". ([GoogleSignIn-iOS README](https://github.com/google/GoogleSignIn-iOS))

## 5. Google Sign-In SDK or raw OAuth

| | Google Sign-In SDK (`GoogleSignIn-iOS`) | Raw OAuth (hand-rolled, or AppAuth-iOS directly) |
|---|---|---|
| macOS support | Yes. macOS 12+ per `Package.swift` (v10.1.0), via SPM. | Yes. |
| Client type | **iOS** client ID, used for "iOS and macOS apps". Redirect is the reversed client ID URL scheme. ([start integrating](https://developers.google.com/identity/sign-in/ios/start-integrating)) | Desktop client, loopback redirect. |
| Dependencies | AppAuth-iOS, GTMAppAuth, gtm-session-fetcher, GoogleUtilities, App Check (from `Package.swift`). | None, or AppAuth only. |
| Token handling | Refresh and Keychain storage handled for you. | About 150 lines: PKCE, loopback listener, token exchange, refresh, Keychain. |
| Best for | Sign in with Google identity plus a few API scopes. | An app that only needs a Calendar token. |

Recommendation: **raw OAuth** with a Desktop client and loopback redirect. Cairn needs a Calendar token, not a Google identity, and avoiding the Firebase-adjacent dependency tree keeps the build lean. The SDK is a reasonable fallback if writing the flow by hand proves fiddly, since it is Google's supported path for macOS.

## 6. Detecting moved or deleted events

**Incremental sync (use this)** ([Synchronize resources efficiently](https://developers.google.com/workspace/calendar/api/guides/sync), [events.list](https://developers.google.com/workspace/calendar/api/v3/reference/events/list)):
1. Do a full `events.list` on Cairn's calendar and store `nextSyncToken`, which appears only on the last page.
2. Later, call `events.list` with `syncToken` and follow `pageToken` until a new `nextSyncToken` arrives. The response contains only changes.
3. Deleted events always appear in a sync result, with `status: "cancelled"`. You can't set `showDeleted=false` with a sync token. A moved event comes back with its new `start` and `end`.
4. `syncToken` can't be combined with `iCalUID`, `orderBy`, `privateExtendedProperty`, `q`, `sharedExtendedProperty`, `timeMin`, `timeMax` or `updatedMin`. Other parameters must match the initial sync, otherwise behaviour is undefined (400 for disallowed combinations).
5. **410 Gone** means the token is invalid, for example expired or after ACL changes. Clear local state and run a full sync again.

Because Cairn owns the calendar, it can sync the whole calendar without a time filter. To map Google events back to Cairn sessions, store the Google event `id`. You can also write a private extended property, but you can't filter on it while using a sync token.

**Push notifications (not viable without a server)** ([Push notifications](https://developers.google.com/workspace/calendar/api/guides/push)):
- `events.watch` sends HTTPS POSTs to a publicly reachable address with a valid TLS certificate whose subject matches the hostname.
- Channels expire, and "there's no automatic way to renew a notification channel".
- Notifications "are not 100% reliable", so you need polling anyway.
- A Mac app has no public endpoint, so this would mean running a relay server, for example a Cloudflare Worker that pushes to the app. That isn't worth it for a personal app.

**Recommended cadence:** sync on launch, on `NSApplication.didBecomeActiveNotification`, and every 5 to 15 minutes while running. Each incremental call is cheap when nothing has changed.

## Open questions for the map

1. Is Cairn single-user (Tejas's Google Account only)? If so, use Personal mode and there is nothing to verify. If not, choose between 7-day re-login in Testing and full sensitive-scope verification.
2. Does Cairn ever need to read other calendars to avoid clashes? If so, it needs an extra scope such as `calendar.events.freebusy` or `calendar.freebusy`.
3. When creating the project, confirm in Cloud Console that `calendar.app.created` is sensitive and that Personal mode offers the Desktop app client type. The help pages say neither.
