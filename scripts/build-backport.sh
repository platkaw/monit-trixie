#!/bin/bash
set -euo pipefail

version=${1:?Debian source version is required}
output=${2:?Artifact directory is required}
dpkg --validate-version "$version"
mkdir -p "$output"
output=$(realpath "$output")

build_dir=$(mktemp -d)
cd "$build_dir"
apt-get source --download-only --only-source "monit=$version"
dpkg-source -x "monit_${version#*:}.dsc" source
cd source

# Trixie ships debhelper compat 13 and does not have the cruft sequence.
sed -i -E '/^[[:space:]]+dh-sequence-cruft,$/d; s/debhelper-compat \(= 14\)/debhelper-compat (= 13)/' debian/control
if [ -f debian/monit.purge ]; then
    purge_paths=$(grep -Ev '^([[:space:]]*#|[[:space:]]*$)' debian/monit.purge)
    expected_paths=$(printf '%s\n' /var/log/monit.log /var/lib/monit/state /var/lib/monit/id)
    if [ "$purge_paths" != "$expected_paths" ]; then
        echo "Review updated debian/monit.purge before backporting." >&2
        exit 1
    fi
    sed -i '/^  purge)$/a\    rm -f -- /var/log/monit.log /var/lib/monit/state /var/lib/monit/id' debian/monit.postrm
fi

export DEBFULLNAME="GitHub Actions"
export DEBEMAIL="github-actions@github.com"
dch -b --newversion "${version}~bpo13+1" --distribution trixie-backports \
    --force-distribution "Backport to Debian 13 (Trixie)."
mk-build-deps --install --remove \
    --tool 'apt-get -y --no-install-recommends' debian/control
dpkg-buildpackage --build=binary --no-sign

cd "$build_dir"
cp -- ./*.deb ./*.buildinfo ./*.changes "$output/"
for package in ./monit_*.deb; do
    test "$(dpkg-deb -f "$package" Version)" = "${version}~bpo13+1"
    dpkg-deb --extract "$package" smoke-test
done
./smoke-test/usr/bin/monit -V
