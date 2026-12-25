#!/usr/bin/env bash
# Builds the Flatpak repository of https://flatpak.nerdz.eu, signed, from the Linux package of a
# release (tool/linux-package.sh). Flatpak runs in Docker, in a privileged container: it makes
# sandboxes of its own.
#
#   FLATPAK_GPG_KEY=~/nerdz-flatpak-repo.asc tool/flatpak-repo.sh OUT_DIR nerdz-X.Y.Z-linux-x64.tar.gz
#
# FLATPAK_GPG_KEY is the file of the secret key that signs the repository (armored, without a
# passphrase). OUT_DIR, which must not exist or be empty, receives the files to serve as
# https://flatpak.nerdz.eu/: repo/, nerdz.flatpakrepo, eu.nerdz.app.flatpakref, index.html, icon.png.
#
# The repository is made from scratch and holds this version only, like the F-Droid one: the
# clients update to it from any other, and download only the files that changed.
set -euo pipefail

fail() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

out=$(realpath -m "${1:?usage: $0 OUT_DIR TARBALL}")
tarball=$(realpath "${2:?usage: $0 OUT_DIR TARBALL}")
key=$(realpath "${FLATPAK_GPG_KEY:?the file of the secret key of the repository}")
cd "$(dirname "$0")/.."
[[ -f $tarball ]] || fail "$tarball is missing"
[[ -f $key ]] || fail "$key is missing"
[[ ! -e $out || -z $(ls -A "$out") ]] || fail "$out is not empty"

# the version of the image is the one of the runtime in linux/flatpak/eu.nerdz.app.yml, which it
# contains
image=ghcr.io/flathub-infra/flatpak-github-actions:gnome-50
read -r name code < <(tool/version.sh)
[[ $(basename "$tarball") == "nerdz-$name-linux-x64.tar.gz" ]] ||
  fail "$(basename "$tarball") is not the package of version $name"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/src" "$work/site"
tar -C "$work/src" -xzf "$tarball"
cp linux/flatpak/eu.nerdz.app.yml "$work/src/"
cp fastlane/metadata/android/en-US/images/icon.png "$work/src/icon-512.png"
cp "$work/src/icon-512.png" "$work/site/icon.png"

# the metainfo, with the changelog of the version (see "F-Droid" in the README)
changelog="fastlane/metadata/android/en-US/changelogs/$((code * 10 + 3)).txt"
[[ -f $changelog ]] || fail "$changelog is missing"
{
  echo "    <release version=\"$name\" date=\"$(git log -1 --format=%cs)\"><description>"
  sed -e 's/^[-*•] *//' -e '/^[[:space:]]*$/d' \
    -e 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' -e 's|.*|      <p>&</p>|' "$changelog"
  echo "    </description></release>"
} > "$work/release.xml"
sed -e "s/@TAG@/v$name/" -e "/^@RELEASE@$/{r $work/release.xml" -e 'd}' \
  linux/flatpak/eu.nerdz.app.metainfo.xml > "$work/src/eu.nerdz.app.metainfo.xml"

# The rest runs in the container, as root. It ends installing the app from the new repository, as a
# user does: that checks the signatures, and that the runtime has the libraries of the app.
cat > "$work/build.sh" <<'INNER'
set -euo pipefail
export GNUPGHOME=/root/gnupg
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --import /key.asc
fingerprint=$(gpg --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')
public=$(gpg --export "$fingerprint" | base64 -w0)
sign=(--gpg-sign="$fingerprint" --gpg-homedir="$GNUPGHOME")

desktop-file-validate /work/src/nerdz/eu.nerdz.app.desktop
appstreamcli validate --no-net /work/src/eu.nerdz.app.metainfo.xml

cd /root
flatpak-builder --disable-rofiles-fuse --force-clean --default-branch=stable \
  --repo=/work/site/repo "${sign[@]}" build /work/src/eu.nerdz.app.yml
flatpak build-update-repo "${sign[@]}" --generate-static-deltas --prune \
  --title=NERDZ --comment="The app of NERDZ" --homepage=https://flatpak.nerdz.eu \
  --icon=https://flatpak.nerdz.eu/icon.png --default-branch=stable /work/site/repo

cat > /work/site/nerdz.flatpakrepo <<END
[Flatpak Repo]
Title=NERDZ
Url=https://flatpak.nerdz.eu/repo/
Homepage=https://flatpak.nerdz.eu
Comment=The app of NERDZ
Description=The app of NERDZ, a community for people who love technology
Icon=https://flatpak.nerdz.eu/icon.png
DefaultBranch=stable
GPGKey=$public
END
cat > /work/site/eu.nerdz.app.flatpakref <<END
[Flatpak Ref]
Title=NERDZ
Name=eu.nerdz.app
Branch=stable
Url=https://flatpak.nerdz.eu/repo/
SuggestRemoteName=nerdz
Homepage=https://flatpak.nerdz.eu
Icon=https://flatpak.nerdz.eu/icon.png
RuntimeRepo=https://dl.flathub.org/repo/flathub.flatpakrepo
IsRuntime=false
GPGKey=$public
END
echo "$fingerprint" > /work/fingerprint

echo "== installing it from the new repository"
gpg --export "$fingerprint" > /root/public.gpg
flatpak remote-add --gpg-import=/root/public.gpg nerdz-test file:///work/site/repo
flatpak install --noninteractive nerdz-test eu.nerdz.app//stable
# The plugins find the library of Flutter through the program, which has the path of lib/.
# libjvm.so is only for libdartjni.so, the bridge to Java: Linux does not load it.
missing=$(flatpak run --env=LD_LIBRARY_PATH=/app/nerdz/lib --command=sh eu.nerdz.app -c \
  'for f in /app/nerdz/nerdz /app/nerdz/lib/*.so; do ldd "$f" 2>/dev/null; done' |
  grep 'not found' | grep -v libjvm.so || true)
[[ -z $missing ]] || { echo "the runtime does not have: $missing" >&2; exit 1; }
INNER

status=0
docker run --rm --privileged -v "$work:/work" -v "$key:/key.asc:ro" "$image" bash /work/build.sh || status=$?
# given back to the calling user, also after an error, so that they can be deleted
docker run --rm -v "$work:/work" "$image" chown -R "$(id -u):$(id -g)" /work
((status == 0)) || fail "the build of the Flatpak failed"

sed -e "s/@VERSION@/$name/" -e "s/@FINGERPRINT@/$(cat "$work/fingerprint")/" \
  linux/flatpak/index.html > "$work/site/index.html"
mkdir -p "$out"
cp -R "$work/site/." "$out/"
echo "Flatpak repository $name: $out"
