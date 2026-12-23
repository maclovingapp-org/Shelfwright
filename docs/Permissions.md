# Permissions

Shelfwright is sandboxed and asks for nothing at launch. It has no privacy (TCC) permissions, no
Full Disk Access, no Accessibility, no helper, no login item and no notifications.

| Capability | Mechanism | Entitlement (project.yml) | When it's used |
|---|---|---|---|
| Reading books you add (drag and drop, Add Books, Open With) | App Sandbox, files the person picks | `com.apple.security.files.user-selected.read-write` | Every import; the sandbox grants access to what is dropped or chosen |
| Library folder you choose, watched folder, books left in place | Security-scoped bookmarks | `com.apple.security.files.bookmarks.app-scope` | Remembered across launches |
| Writing details into EPUBs left in place | Same bookmarks (read-write) | as above | Only when you choose Write Details into File |
| Importing a calibre library | Folder the person picks; opened read-only and immutable | `files.user-selected.read-write` | File › Import calibre Library |
| Sending to an e-reader | The reader's disk, allowed once through an open panel, then a bookmark | as above | When you allow a reader and send to it |
| Open Library lookups | Outgoing network | `com.apple.security.network.client` | Only when you choose Look Up; sends the ISBN, or title and author |
| Update checks | Outgoing network (Sparkle through MaclovingKit) | `com.apple.security.network.client` | Check for Updates, and Sparkle's scheduled checks |
| Installing updates | Sparkle's installer launcher service | `com.apple.security.temporary-exception.mach-lookup.global-name` (`…-spks`, `…-spki`) | When an update is installed |

The reader's web view has no network: a content rule blocks every http, https, ftp and websocket URL,
and its storage is non-persistent. Links in books open in the default browser only when clicked.

**If the owner makes Shelfwright a membership app:** MaclovingKit's Release builds keep the sign-in
token in the shared Keychain group `YOURTEAMID.com.airlystudio.macloving`, so the Keychain Sharing
entitlement (`keychain-access-groups`) must be added then (see OWNER-TODO.md).

Logs never contain file contents, book titles or full paths (`os.Logger`, public strings are only
operation names and timings). There is no telemetry and no account other than the Macloving sign-in
for membership apps.
