# Laterly: capabilities and permissions

Laterly is sandboxed (App Sandbox) and ships with Hardened Runtime. It asks for a macOS permission only when
the person uses the feature that needs it. This table matches `project.yml` (which writes
`Config/Laterly.entitlements` and `Config/LaterlyShare.entitlements`) and `App/Info.plist`.

| Capability | Mechanism | Why | When it's asked for |
|---|---|---|---|
| Fetch saved pages and their pictures | Sandbox: `com.apple.security.network.client` | The pages people save are downloaded once, plus their images. Also Sparkle's update check to macloving.app. | Never asked: an entitlement, no prompt. |
| Plain `http://` pages | Info.plist `NSAppTransportSecurity › NSAllowsArbitraryLoads` | Many saved pages are still served over plain http. Only addresses the person saved are fetched. | Not a prompt. |
| Import and export files | Sandbox: `com.apple.security.files.user-selected.read-write` | Reading the export file the person chooses in the Open panel; writing where they choose in the Save panel. | The system Open/Save panel is the consent. |
| Share extension → app | Sandbox: `com.apple.security.application-groups` = `group.com.macloving.laterly` (app and extension) | The extension writes the shared link into a queue folder in the group container and returns at once. | Never asked. The extension may need to be turned on in System Settings › General › Login Items & Extensions › Sharing. |
| Save the front browser tab | Hardened Runtime/Sandbox: `com.apple.security.automation.apple-events` plus `temporary-exception.apple-events` for Safari, Safari Technology Preview, Chrome, Chrome Beta, Arc, Brave, Edge, Vivaldi, Opera, Orion; Info.plist `NSAppleEventsUsageDescription` | One Apple Event asks the front browser for its tab's address and title. Nothing else is read. | Privacy (TCC) › Automation, asked by macOS the first time the person uses the shortcut in each browser. Optional: Share menu and paste work without it. Live status in Settings › Saving and on the onboarding page. |
| Global "save tab" shortcut | Carbon `RegisterEventHotKey` | Fires only for the chosen key combination. | No permission: no Input Monitoring or Accessibility needed. |
| Sparkle updates (sandboxed) | `temporary-exception.mach-lookup.global-name` for `com.macloving.laterly-spks` and `-spki`; Info.plist `SUEnableInstallerLauncherService` | Sparkle's installer XPC services, as in Notlet. | Never asked. |
| Open at login | `SMAppService.mainApp` | Off by default; turned on in Settings › General. | macOS may ask for approval in Login Items. |

Not used: Accessibility, Input Monitoring, Screen Recording, Full Disk Access, Notifications, Contacts,
Location, camera, microphone, iCloud, push. No telemetry, analytics or accounts.

## Network use

- Only the addresses people save (and the images and PDFs those pages contain), one request per page plus
  its images, with a normal Safari-like user agent, no cookies (pages fetch as signed out), no cache, and
  `DNT: 1`. At most three pages at once, never two at once from the same site, and at least a second between
  requests to one site. Failed pages are retried after 15 minutes, 1 hour, 6 hours, 1 day and 3 days; a
  404/410 page stops after three tries. Nothing is refetched in the background without a reason.
- Tracking parameters (utm_*, fbclid, gclid, mc_cid and about 80 more) are removed before a link is stored.
- Sparkle checks macloving.app for updates once the update key is configured.
- Nothing about what people save is sent anywhere else. Logs never contain addresses, titles or text.

## The Share extension

Sandboxed, App Group only, no network. It shows the page's title and an optional tags field, writes one small
JSON file per link into the group's `Queue` folder (atomically), posts a Darwin notification and closes. If
Laterly isn't running it opens it in the background so the page is fetched soon.
