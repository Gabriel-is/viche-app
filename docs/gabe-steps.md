# Gabe's steps: signing, push and TestFlight

Everything here uses the paid Apple team you already have. None of it costs
money. Do them in order; each step is one action.

## 1. Note your Team ID

Open https://developer.apple.com/account and click **Membership details**.
Copy the **Team ID** (10 characters). Steps 6 and 8 use it.

## 2. Make the App Group

Open https://developer.apple.com/account/resources/identifiers/add/applicationGroup
- Description: `Viche`
- Identifier:
```
group.ai.my2b.viche
```
Click **Continue**, then **Register**.

(The Mac app uses the same group through its provisioning profile, which Xcode makes in step 8. If a Mac build ever can't share data with its widgets, the app still works: it falls back to its own folder, and only the widgets go stale.)

## 3. Make the app's ID

Open https://developer.apple.com/account/resources/identifiers/add/bundleId
- Choose **App IDs**, then **App**, then **Continue**.
- Description: `Viche`
- Bundle ID: **Explicit**:
```
ai.my2b.viche
```
- Tick **App Groups** (click **Configure**, pick `group.ai.my2b.viche`) and **Push Notifications**.
- Click **Continue**, then **Register**.

## 4. Make the widgets' ID

Same page: https://developer.apple.com/account/resources/identifiers/add/bundleId
- **App IDs**, **App**, **Continue**. Description: `Viche Widgets`
- Bundle ID: **Explicit**:
```
ai.my2b.viche.widgets
```
- Tick **App Groups** (configure: `group.ai.my2b.viche`). Click **Continue**, then **Register**.

## 5. Make the push key (.p8)

Skip this if you already have an APNs key for the team: one key works for every app.

Open https://developer.apple.com/account/resources/authkeys/add
- Key name: `Viche push`
- Tick **Apple Push Notifications service (APNs)**, click **Configure**, choose **Sandbox & Production**, **Save**.
- Click **Continue**, then **Register**, then **Download**. Apple lets you download it only once.
- Note the **Key ID** shown on the page.

Leave the file in `~/Downloads` as `AuthKey_<KEY ID>.p8`. Step 7 reads it from there and stores it as a Supabase secret; keep a copy in your password manager, then delete it from Downloads.

## 6. Make the app in App Store Connect

Open https://appstoreconnect.apple.com/apps, click **+**, then **New App**.
- Platforms: **iOS** and **macOS**
- Name: `Viche` (if Apple says it's taken, use `Viche Rooms`)
- Primary language: English (U.S.)
- Bundle ID: `ai.my2b.viche`
- SKU:
```
viche
```
- User access: **Full Access**. Click **Create**.

## 7. Push secrets and the webhook (server)

These come from the cloud-mcp push work (branch `feat/viche-push`: https://github.com/Gabriel-is/cloud-mcp/tree/feat/viche-push; its PR replaces the closed #87). Do them only once that PR is merged and deployed. Do them after migrations 032, 033 and 034 (the web app's) and 035 (push) are applied, in that order:
https://supabase.com/dashboard/project/ouvjmcueerqpbofqfhlh/sql

Mini, zsh, in `~/code/cloud-mcp` (replace `<KEY_ID>` and `<TEAM_ID>`):
```
npx --yes supabase@3.1.0 secrets set --project-ref ouvjmcueerqpbofqfhlh APNS_KEY_P8="$(cat ~/Downloads/AuthKey_<KEY_ID>.p8)"
```
```
npx --yes supabase@3.1.0 secrets set --project-ref ouvjmcueerqpbofqfhlh APNS_KEY_ID=<KEY_ID> APNS_TEAM_ID=<TEAM_ID> APNS_BUNDLE_ID=ai.my2b.viche
```
```
VICHE_HOOK_SECRET=$(openssl rand -hex 32) && npx --yes supabase@3.1.0 secrets set --project-ref ouvjmcueerqpbofqfhlh VICHE_HOOK_SECRET=$VICHE_HOOK_SECRET && echo $VICHE_HOOK_SECRET
```
Then the Database Webhook: https://supabase.com/dashboard/project/ouvjmcueerqpbofqfhlh/integrations/webhooks/overview, **Create a new hook**:
- Name `viche_push`, table `room_messages`, event **Insert** only, type **HTTP Request**, method `POST`
- URL:
```
https://ouvjmcueerqpbofqfhlh.supabase.co/functions/v1/viche-push/push
```
- Timeout `5000`. Add a header named `x-viche-hook` with the value the last command printed. Click **Create webhook**.

## 8. Upload to TestFlight

Uses the App Store Connect API key from your one-time list (Users and Access, Integrations, App Store Connect API: https://appstoreconnect.apple.com/access/integrations/api). Put its `.p8` in `~/.appstoreconnect/`.

Mini, zsh (replace the four values):
```
cd ~/code/viche-app && VICHE_TEAM_ID=<TEAM_ID> ASC_KEY_ID=<ASC_KEY_ID> ASC_ISSUER_ID=<ISSUER_ID> ASC_KEY_PATH=~/.appstoreconnect/AuthKey_<ASC_KEY_ID>.p8 scripts/testflight.sh ios
```
For the Mac app, the same with `macos` at the end:
```
cd ~/code/viche-app && VICHE_TEAM_ID=<TEAM_ID> ASC_KEY_ID=<ASC_KEY_ID> ASC_ISSUER_ID=<ISSUER_ID> ASC_KEY_PATH=~/.appstoreconnect/AuthKey_<ASC_KEY_ID>.p8 scripts/testflight.sh macos
```
After Apple processes the build (10 to 30 minutes), open https://appstoreconnect.apple.com/apps, pick Viche, **TestFlight**, and add yourself and anyone else who should get it as testers. Install the TestFlight app on each iPhone: https://apps.apple.com/app/testflight/id899247664

## 9. On each device

Open Viche, sign in with the my2b.ai account, and allow notifications when asked. Long-press the Home Screen (or right-click the Mac desktop, **Edit Widgets**) and add **Viche**: "Mentions and unread", "Latest in a conversation" or "Pinned card".
