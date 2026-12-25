# NERDZ app

The NERDZ app for Android and iOS, written in Flutter. It also runs on the Linux desktop, which is handy for development.

Users log in with their NERDZ account through OAuth2: the app opens the NERDZ authorization page, where the user logs in and authorizes the app, so the app never sees the password.

## Features

The app covers everything the Minimal template (`tpl/1`) of the website offers, and its settings. Changing the username, the e-mail address or the password, deleting the account and managing OAuth2 applications stay on the website.

- **Home feed**: everything, following, or by language (Italiano, English); infinite scroll and pull to refresh. While the app is on screen it looks for new posts every minute: they appear at the top, or behind a button when you are reading further down or writing. A tap on Home looks for them at once, and one on the logo loads the home again, as on the website.
- **Posts**
  - Full BBCode rendering: bold, italic, underline, strike, links, images, videos, code with syntax highlighting and a copy button, quotes, spoilers, lists, alignment, `[user]`, `[project]`, `#hashtags`; long posts collapse.
  - The videos uploaded to NERDZ play in the app on Android and Linux, in the browser on the other systems (they are WebM). In the wide layout they play inside the post, or in a window.
  - The video files of other hosts (mp4, mov...) play in the same way on Android, and on Linux when GStreamer has the decoders of H.264 and AAC (gst-libav, or the "bad" plugins); without them they open in the browser, and a bar says so once.
  - Vote, bookmark, share, copy the link, open it in the browser.
  - Lurk, lock notifications (author), edit, delete, close and reopen the comments.
  - Who voted, and the history of the edits.
  - React with the small animations of NERDZ, see who reacted (a long press, or the mouse over a reaction), upload your own images for everyone (with 1000 comments).
  - Write on your profile, on someone else's profile, or in a project, in a language, and as news where you can (your profile, or a project you own or are a member of).
  - A BBCode editor with a toolbar and a preview.
- **Comments**
  - Live: new comments appear while the post is open.
  - Vote, react, quote, edit, delete, load older comments.
  - Who voted, the history of the edits; mute someone's comments on a post.
- **Profiles**
  - Biography, quotes, interests, contacts, birthday, online status and device.
  - Follow, private message, whitelist, blacklist.
  - Followers, following and friends lists.
- **Projects**
  - Description, goal, website, members, followers, follow; post in the project when allowed.
  - Create a project; the owner edits it, manages its members and deletes it; a member can leave it.
- **Search**: users, projects, posts and `#tags`; popular and recent tags; the directories of all users and all projects.
- **Notifications**
  - Comments, posts on your profile or in your projects, mentions, followers, project followers, membership and ownership.
  - Grouped per post, mark all read; tapping one opens what it is about.
- **Private messages**: conversations, unread markers, live chat, new conversation, votes and reactions, delete a message or a conversation.
- **Settings**
  - Profile, contacts, account (name, birthday, time zone), privacy and languages.
  - Blacklist and whitelist.
  - Theme and notifications.
- **Columns** on tablets and desktops, when the window is at least 840 wide and 480 high (logical pixels).
  - A tapped post, profile, project, conversation or search opens in a column on the right of the home; its title is in italics, and the next one takes its place. A double tap on the title makes the column persistent. A post dragged there (with a finger, after a long press) gets a persistent column of its own.
  - A column moves when its header is dragged.
  - Images open in a window over the layout.
  - Page up/down and the up/down arrows scroll the list under the mouse; while writing, page up/down scroll the one of the field.
  - Persistent columns come back at the next start.
  - A click with the middle button on the header of a column, or of a pane, closes it.
  - A short tour explains all this the first time the window is this large, and again from Settings → Desktop layout. `tool/tour-shots.sh` takes its screenshots again (`assets/tour/`), when the layout changes.
  - Search, notifications, messages and the user's section open in a temporary pane on the left; the settings cover the columns and leave them as they were.
- **Back** with the back button of the mouse: in the wide layout, in the column or pane under it.
- **Primary selection** on Linux: the text selected in the messages and in the text fields, and the middle button to paste it in a field.
- **Bookmarks**, followed projects, log out.
- **Badges** for unread notifications and messages.

## Notifications

There are three channels, from fastest to the fallback:

1. **Websocket** (`/v1/stream/me/notifications`) while the app is open.
   - Badges, lists and open pages update live.
   - A system notification is shown, except for the conversation or post already on screen.
2. **Push notifications** when the app is in background or closed.
   - **FCM** in the Google Play and App Store builds. The API sends them when a service account is configured (`FCMServiceAccountFile` in the API configuration).
   - **UnifiedPush** in the F-Droid build, through the distributor installed on the phone (ntfy, for instance). The API sends Web Push messages, encrypted for the app and signed with its VAPID key (`VAPIDKeyFile` in the API configuration). The app gets the key from `GET /v1/me/devices/vapid`. If the app is closed, the distributor starts it in background (`main` with `--unifiedpush-bg`), and it shows the notification.
   - The app registers its token (FCM) or its endpoint and keys (UnifiedPush) at `POST /v1/me/devices`.
3. **Periodic check** when push is not configured, or the phone has no UnifiedPush distributor.
   - Every 15 minutes, WorkManager on Android and BGTaskScheduler on iOS fetch the unread notifications and show the new ones.
   - Settings says why notifications are not instant. When the app comes back to the foreground without a registration, it tries again: for instance after the user installs ntfy, or opens it for the first time (until then Android does not deliver it the request).

On Linux there is only the websocket: notifications arrive while the app is open.

To enable push:
1. Create a Firebase project with the Android app `eu.nerdz.app` and the iOS app `eu.nerdz.app`.
2. Build with `--dart-define=FCM_API_KEY=… FCM_APP_ID=… FCM_SENDER_ID=… FCM_PROJECT_ID=…`.
3. Give the API the service account JSON.
4. iOS also needs an APNs key uploaded to Firebase and the Push Notifications capability.

## Development

Needs Flutter 3.50 or newer. The `dev/` folder holds a complete NERDZ stack in Docker:

- **postgres** on 56432: the schema, the API migrations and test data. The test users include `tester`/`tester123` and `ada`/`adaada123`.
- **api** on 57536.
- **site** (the PHP website) on 58090.

It uses the sources of the API and of the website, by default `../../api` and `../../php/websites/nerdz.eu`. Set `NERDZ_API_SRC` and `NERDZ_SITE_SRC` to use other checkouts, for example ones of the branches listed under Production. The website checkout needs its Composer dependencies in `class/vendor`.

```sh
# the names must resolve to 127.0.0.1
echo '127.0.0.1 local.nerdz.eu www.local.nerdz.eu api.local.nerdz.eu static.local.nerdz.eu' | sudo tee -a /etc/hosts

cd dev
GID=$(id -g) docker compose up -d --build
cd ..

flutter run --dart-define-from-file=dev/app-dev.json
```

The seed registers the app as OAuth2 client 1. It is a public client: an empty secret, with PKCE required, and the `base:read,write` scope. Its redirect URI is `eu.nerdz.app://oauth2redirect`.

On the Linux desktop the OAuth redirect to a custom scheme cannot reach the app. To start already logged in, pass a token obtained from the API: `--dart-define=NERDZ_DEV_ACCESS_TOKEN=… --dart-define=NERDZ_DEV_REFRESH_TOKEN=…`.

From the Android emulator the host is `10.0.2.2`. Debug builds allow plain HTTP to it and to `*.local.nerdz.eu`.

### Code quality

`tool/check.sh` runs every check, and CI (`.github/workflows/ci.yml`) runs the same script before it builds for Android (the iOS build runs only for releases, in `release.yml`):

- **Format**: `dart format`, 120 columns (`formatter` in `analysis_options.yaml`).
- **Analyzer**: the [very_good_analysis](https://pub.dev/packages/very_good_analysis) rules plus strict casts, inference and raw types. Infos fail the check too, and a future that is neither awaited nor wrapped in `unawaited()` is an error.
- **[dart_code_linter](https://pub.dev/packages/dart_code_linter)**: limits on complexity, nesting and function size; Flutter rules such as `use-setstate-synchronously`; unused code, unused files and nullable parameters that are never null.
- **Tests**: `flutter test --coverage`, which writes `coverage/lcov.info`.

```sh
tool/check.sh          # all checks
tool/check.sh --fix    # apply dart fix and the formatter first
tool/check.sh --build  # also build the Android debug APK
```

The scripts in `tool/` don't need Flutter on the PATH: they take the SDK from `FLUTTER_ROOT` or from `flutter.sdk` in `android/local.properties`.

## Production

1. Deploy the API and website changes this app needs, with the API migrations in `db/migrations/`.
2. Register the app on the website, in Settings → Applications → Create:
   - type **Mobile, desktop or browser app** (a public client: no secret, PKCE);
   - redirect URI `eu.nerdz.app://oauth2redirect`;
   - every scope (`base:read` and `base:write`).

   Its Client ID is the `NERDZ_CLIENT_ID` of the build. Public clients need the API migration `db/migrations/002_public_oauth2_clients.sql` and the website change that adds the client type.
3. Build with `--dart-define=NERDZ_CLIENT_ID=<its id>`. It defaults to `12`, the client of www.nerdz.eu; the API and website URLs default to `https://api.nerdz.eu` and `https://www.nerdz.eu`.
4. Build the Android release with `tool/release.sh` (below).

### Releasing to Google Play

Play wants an App Bundle (`.aab`) signed with an upload key. With Play App Signing, which you turn on when you create the app, Google keeps the key that signs what users install, so a lost upload key can be reset.

**Once**: create the upload key, outside the repository, and keep it and its password safe:

```sh
keytool -genkey -v -keystore ~/nerdz-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

and write `android/key.properties` (ignored by git):

```properties
storePassword=…
keyPassword=…
keyAlias=upload
storeFile=/home/you/nerdz-upload.jks
```

Without `key.properties` release builds are signed with the debug key, so `flutter run --release` still works, but Play refuses them.

**Each release**, locally:

```sh
cp release.example.json release.json   # once: the production NERDZ_CLIENT_ID and the FCM_* values
tool/release.sh                        # checks, then build/app/outputs/bundle/release/app-release.aab
```

The version comes from `pubspec.yaml` (or `--version X.Y.Z`); the version code is `MAJOR*1000000 + MINOR*1000 + PATCH`. Bump `version: X.Y.Z+CODE` in `pubspec.yaml` before tagging a release: the release workflow refuses a tag that differs from it (`tool/version.sh --check`), since F-Droid reads the version from there. Play refuses a version code it has already seen, so every upload needs a new version. The script refuses to build without the upload key and checks the signature of the bundle.

Upload the bundle in the Play Console, together with `build/app/outputs/mapping/release/mapping.txt` to deobfuscate crash reports.

**From CI**: push a tag `vX.Y.Z` and `.github/workflows/release.yml` builds version X.Y.Z with the same script, keeps the bundle and the mapping as artifacts of the run and, when a service account is set, uploads them to Play's closed testing track, unless `PLAY_TRACK` says otherwise. Settings → Secrets and variables → Actions (or the `release` environment):

| Name | Kind | Value |
| --- | --- | --- |
| `ANDROID_UPLOAD_KEYSTORE_BASE64` | secret | `base64 -w0 ~/nerdz-upload.jks` |
| `ANDROID_UPLOAD_STORE_PASSWORD`, `ANDROID_UPLOAD_KEY_PASSWORD` | secrets | the passwords |
| `ANDROID_UPLOAD_KEY_ALIAS` | secret | `upload` |
| `NERDZ_CLIENT_ID` | variable | the production OAuth2 client id |
| `FCM_API_KEY`, `FCM_APP_ID`, `FCM_SENDER_ID`, `FCM_PROJECT_ID` | secrets | optional: push notifications |
| `PLAY_SERVICE_ACCOUNT_JSON` | secret | optional: the JSON key of a Google Cloud service account invited in Play Console → Users and permissions with the release permissions of the app |
| `PLAY_RELEASE_STATUS` | variable | optional: `draft` (default) or `completed` |
| `PLAY_TRACK` | variable | optional: the tracks of the upload, comma-separated without spaces (the upload action does not trim them), e.g. `internal,alpha`: `alpha` (default: Play's closed testing track), `internal`, the name of a closed track you created, `beta` (open testing) or `production` |

The Play API cannot create an app's first release: upload the first bundle by hand. Until the app is published, uploads must stay drafts (the default); then set `PLAY_RELEASE_STATUS` to `completed` so they go out to the testers at once. Releases go to the tracks in `PLAY_TRACK`, by default straight to the closed testers; from there they are promoted, by hand in the Play Console, to production.

### F-Droid

F-Droid builds the app from source with a recipe that `tool/fdroid-recipe.sh` prints (`metadata/eu.nerdz.app.yml` of [fdroiddata](https://gitlab.com/fdroid/fdroiddata), where the copy that counts lives) and finds new versions by their `vX.Y.Z` tags and the version in `pubspec.yaml`.

Its build has no Firebase: `tool/fdroid-prepare.sh` replaces `lib/state/push.dart` with `lib/state/push_unifiedpush.dart`, removes the Firebase packages and settings, and leaves the APK unsigned. Push notifications come through UnifiedPush; without a distributor, the app checks for new notifications every 15 minutes in background. The store listing is in `fastlane/metadata/android/`.

There is one APK per ABI, each with its own version code: `10*CODE + 1` (armeabi-v7a), `+ 2` (arm64-v8a), `+ 3` (x86_64), where `CODE` is the one of `pubspec.yaml`. F-Droid shows a changelog per version code: write the one of a version in `fastlane/metadata/android/en-US/changelogs/<10*CODE + 3>.txt` and link the other two codes to it (`ln -s 10000063.txt 10000061.txt`, the same for `…62`). The release workflow uses it as the notes of the GitHub release. The app bundles it too: it shows it once after an update, and from Settings → About, next to the commit it was built from (every release build passes `--dart-define=NERDZ_COMMIT=$(git rev-parse HEAD)`: `tool/release.sh`, `tool/linux-package.sh` and the F-Droid recipe). A test checks that the version of `pubspec.yaml` has its changelog, so write it in the commit that bumps the version.

**Reproducible builds**: `tool/fdroid-build.sh` runs `fdroid build` of that recipe in F-Droid's build server image, in the same folders (`/home/vagrant/build/eu.nerdz.app`), because the paths end up in the compiled code. Our APKs are then F-Droid's byte for byte, plus our signature: F-Droid checks it and publishes the APKs signed by us (the recipe's `Binaries` and `AllowedAPKSigningKeys`), so users can move between F-Droid and fdroid.nerdz.eu.

```sh
tool/fdroid-build.sh          # build/fdroid/unsigned/eu.nerdz.app_<code>.apk, as F-Droid makes them
FDROID_APK_KEYSTORE=… FDROID_APK_PASSWORD=… tool/fdroid-build.sh --sign   # also build/fdroid/, signed
```

It builds the commit of `HEAD` (uncommitted changes are not built) and needs Docker.

**fdroid.nerdz.eu**: our own F-Droid repository, which users add with `https://fdroid.nerdz.eu/fdroid/repo` (the page there has the link with the key fingerprint and a QR code). On every `vX.Y.Z` tag the `fdroid` job of the release workflow builds the APKs signed with the APK key, attaches them to the GitHub release of the tag (where F-Droid downloads them), makes the repository with `tool/fdroid-repo.sh` (index signed with the repository key) and uploads it with rsync to `~/nerdz/fdroid` on the server, which nginx serves. The repository holds the latest version.

| Name | Kind | Value |
| --- | --- | --- |
| `FDROID_APK_KEYSTORE_BASE64` | secret | the keystore of the APK key (alias `nerdz-fdroid`), base64 |
| `FDROID_APK_PASSWORD` | secret | its password (store and key) |
| `FDROID_REPO_KEYSTORE_BASE64` | secret | the keystore of the repository key (alias `nerdz-fdroid-repo`), base64 |
| `FDROID_REPO_PASSWORD` | secret | its password (store and key) |
| `FDROID_DEPLOY_SSH_KEY` | secret | the SSH key that may only rsync into `~/nerdz/fdroid` (`rrsync` in `authorized_keys`) |
| `FDROID_DEPLOY_TARGET` | variable | the account on the server, `user@host` |
| `FDROID_DEPLOY_KNOWN_HOSTS` | variable | the server's host key, a `known_hosts` line |

Losing the APK key means users must uninstall the app to update it; losing the repository key means they must add the repository again. Keep both backed up.

### Linux

The easiest way to install it is [Flatpak](#flatpak), which also updates it: `flatpak install https://flatpak.nerdz.eu/eu.nerdz.app.flatpakref`.

On every `vX.Y.Z` tag the `linux` job of the release workflow builds the app on Ubuntu 22.04, so it runs on glibc 2.34 and newer (Ubuntu 22.04, Debian 12, Fedora 35 and later), and attaches `nerdz-X.Y.Z-linux-x64.tar.gz` to the GitHub release. To install it for the current user, in `~/.local`, with a menu entry:

```sh
tar xf nerdz-X.Y.Z-linux-x64.tar.gz && nerdz/install.sh
```

The window has a title bar of its own, in the colours of the app; Settings → System title bar goes back to the one of the desktop (kept in `~/.config/eu.nerdz.app/window.ini`, with the size of the window, and read when the app starts: a bar offers to restart it).

The app needs GTK 3, WebKitGTK 4.1 (the login page), GStreamer with its "good" plugins (the videos: `gstreamer1.0-plugins-good`; the ones of other hosts need `gstreamer1.0-libav` too, or they open in the browser), the Noto Color Emoji font (the emojis: `fonts-noto-color-emoji`) and a keyring that implements the Secret Service (GNOME Keyring, KWallet, KeePassXC), where it keeps the login. `tool/linux-package.sh` builds the same tarball locally; building needs `clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libwebkit2gtk-4.1-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev` (Debian/Ubuntu names).

### Flatpak

**flatpak.nerdz.eu** is our own Flatpak repository, for x86_64; the page there says how to add it. After the `linux` job, on every `vX.Y.Z` tag, the `flatpak` job of the release workflow packs the tarball of the GitHub release (the same files, nothing is compiled again) with `tool/flatpak-repo.sh`, signs the repository and uploads it with rsync to `~/nerdz/flatpak` on the server, which nginx serves. The repository holds the latest version.

- `linux/flatpak/eu.nerdz.app.yml` is the manifest: the GNOME runtime, which has all the app needs (WebKitGTK, GStreamer with the decoders of the videos, the emojis), and the permissions of the sandbox. The app cannot read the files of the user: it gets the ones chosen in the file dialog. When the runtime reaches its end of life, change its version there and in the image of `tool/flatpak-repo.sh`.
- `linux/flatpak/eu.nerdz.app.metainfo.xml` is what the software centers show; the changelog of the version is added to it.
- `linux/flatpak/index.html` is the page of flatpak.nerdz.eu.

In the sandbox the preferences are in `~/.var/app/eu.nerdz.app/config` instead of `~/.config`.

```sh
FLATPAK_GPG_KEY=~/nerdz-flatpak-repo.asc tool/flatpak-repo.sh OUT_DIR nerdz-X.Y.Z-linux-x64.tar.gz   # needs Docker
```

To publish the version of a tag again: Actions → Release → Run workflow, with the tag and the job `flatpak`.

| Name | Kind | Value |
| --- | --- | --- |
| `FLATPAK_REPO_GPG_KEY` | secret | the GPG key that signs the repository, armored, without a passphrase |
| `FLATPAK_DEPLOY_SSH_KEY` | secret | the SSH key that may only rsync into `~/nerdz/flatpak` (`rrsync` in `authorized_keys`) |
| `FDROID_DEPLOY_TARGET`, `FDROID_DEPLOY_KNOWN_HOSTS` | variables | the server, the same as F-Droid's |

Losing the GPG key means users must remove the repository and add it again: keep it backed up.

## Code

| Path | Contents |
| --- | --- |
| `lib/config.dart` | build-time configuration (`--dart-define`) |
| `lib/api/` | OAuth2 + PKCE (`auth.dart`), the REST client with token refresh (`client.dart`), the Secret Service client for the login on Linux (`keyring.dart`), models |
| `lib/bbcode/` | BBCode parser |
| `lib/state/` | session (`app_state.dart`), live and system notifications (`notification_center.dart`), the columns of the wide layout (`deck.dart`) and what each shows (`page_spec.dart`), push (`push.dart` through FCM, `push_unifiedpush.dart` through UnifiedPush in the F-Droid build, `push_device.dart` what they share) |
| `lib/widgets/` | message renderer, post card, post list, BBCode editor, avatar |
| `lib/ui/` | the pages; `shell.dart` picks the layout, `wide_shell.dart` is the one with the columns |
| `linux/flatpak/` | the Flatpak: manifest, metainfo, page of the repository |
| `dev/` | the local NERDZ stack |

## License

The NERDZ app is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. See [LICENSE](LICENSE).
