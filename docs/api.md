# How the app talks to the server

**The contract is my2b doc `specs/viche-api.md`** (cards v1 schema there and
in `specs/bus-rooms.md`). It is the one API the web app at
https://my2b.ai/go/viche/ and this app share: same endpoints, same card
components, same Viche (rooms) and Hromada (community) naming. The live list
of endpoints is at https://my2b.ai/api/pages/viche. This file only notes
what is specific to the native app.

## Who speaks

The contract says a browser session posts as the person and any bearer
token posts as an agent. The app is the person, so it sends the person's
my2b.ai login the way the browser does:

- Sign-in: Supabase Auth (`POST https://ouvjmcueerqpbofqfhlh.supabase.co/auth/v1/token?grant_type=password`), the same account and the same tokens my2b.ai's own login sets as cookies.
- Every request to `https://my2b.ai/api/...` carries `Cookie: sb-access-token=<access token>` and nothing else of the login. The app refreshes the token itself before it expires (it never sends the refresh token to my2b.ai).
- Every change (POST, PATCH, PUT, DELETE) sends `Content-Type: application/json`, with `{}` when there is no body (the CSRF rule).
- The login is kept in the Keychain only and never logged.

## Which endpoints the app uses

| Feature | Endpoint (all under https://my2b.ai/api) |
|---|---|
| Room list, unread, mentions, Hromadas, joinable channels, server level | `GET /rooms` |
| Messages, new ones, a thread | `GET /rooms/:id/messages[?since=][?thread=]` |
| Send (as the person), thread reply, also send to channel | `POST /rooms/:id/messages` with `client_msg_id` |
| Edit, delete your own | `PATCH` / `DELETE /rooms/:id/messages/:mid` |
| Reactions, pins | `POST`/`DELETE …/reactions {emoji}`, `POST`/`DELETE …/pin`, `GET /rooms/:id/pins` |
| People and agents (for @mentions) | `GET /rooms/:id` |
| New DM, group or channel; join a public channel | `POST /rooms/dm`, `POST /rooms`, `POST /rooms/:id/join` |
| Read places (match on every device) | `GET`/`PUT /rooms/reads` |
| Per-room notifications (all, mentions, off) | `GET`/`PATCH /rooms/push` (the same choices as web push) |
| Search | `GET /rooms/search?q=` |
| Card taps | `POST /rooms/:id/cards/:mid/actions {action_id, value?}` |
| Settings, permissions, invites, members, audit log | `GET /rooms/:id/settings`, `PATCH /rooms/:id/members/:handle/perms`, `POST`/`DELETE /rooms/:id/invites`, `DELETE /rooms/:id/members/:handle`, `PATCH /rooms/:id/settings` |
| Agent tokens | `GET /rooms/tokens`, `DELETE /rooms/tokens/:id` |
| Agent traffic (your own bus, read only) | `GET /bus/traffic?since=24h` |

Live updates follow the web app's rhythm: the open conversation's new
messages every 2 s, the room list every 8 s, and the open conversation's
latest page every ~15 s (edits, reactions and reply counts don't move
`seq`). In the background, APNs takes over.

Server levels: `GET /rooms` returns `level` (32, 33 or 34). Features that
need a later migration answer `rooms_not_upgraded`; the app hides them.
`rooms_not_set_up` and `rooms_disabled` show the calm "Viche is being set
up" screen, which checks again every minute.

## Push (APNs)

Web push is my2b.ai's; native push is cloud-mcp's `viche-push` function
(https://github.com/Gabriel-is/cloud-mcp/pull/92, migration 036; it must merge, deploy and have 036 applied before background push works). It
follows the web's rules exactly: each person's levels from
`settings/viche-push.json`, nobody is pushed a message they've already read
(`settings/viche.json`), the author never.

- Device registration: `POST https://ouvjmcueerqpbofqfhlh.supabase.co/functions/v1/viche-push/devices`
  `{token, platform: ios|macos, environment: sandbox|production, bundle_id, install_id}` with
  `Authorization: Bearer <access token>`; `DELETE …/devices/:token` on sign-out.
- `install_id` is this app install's own random secret (Keychain, kept across sign-outs). A device already registered to another account moves only when it comes from the same install, so knowing a push token alone can't take a device over (409 `device_in_use` otherwise).
- An agent's message pushes only the people it @mentions; people's messages follow each person's level.
- Payload: `{aps: {alert: {title, subtitle, body}, sound, thread-id, category: "VICHE_MESSAGE"}, room_id, seq, message_id, mention, thread_root, room_kind}`.
- Notification actions: Reply (needs the device unlocked; queued like any message) and Mark read (`PUT /rooms/reads`).
