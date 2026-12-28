"""Exercise the public build and release commands without signing or contacting Apple."""

import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest


IDENTITY = "Developer ID Application: Example (ABCDE12345)"
INSTALLER = "Developer ID Installer: Example (ABCDE12345)"
PACKAGE = "Resources/Gari Admin Helper.pkg"
PROFILE = "Test Profile"
SUBMISSION = "11111111-1111-1111-1111-111111111111"
DIGEST = hashlib.sha256(b"reviewed").hexdigest()
FINAL_DIGEST = hashlib.sha256(b"reviewed+ticket").hexdigest()

# Only these stand-ins can touch the fake identity, disk image or notary service.
TOOLS = r'''#!/bin/zsh
set -eu
tool=${0:t}
echo "$tool $*" >> "$FIXTURE/calls"
case "$tool" in
    swift)
        if [[ "$*" == *--show-bin-path* ]]; then echo "$FIXTURE/bin"; fi
        if [[ "$*" == *-sectcreate* ]]; then
            for arg; do
                if [[ -f "$arg" ]]; then cat "$arg" >> "$FIXTURE/bindings"; fi
            done
        fi ;;
    sips|iconutil)
        touch "${@[-1]}" ;;
    security)
        if [[ "$*" != *codesigning* ]]; then
            [[ $FAIL != no_installer ]] || exit 0
            name=$INSTALLER
            [[ $FAIL != other_installer ]] || name=${name/ABCDE12345/ZZZZZ12345}
            echo "  1) CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC \"$name\""
            if [[ $FAIL == many_installers ]]; then
                echo "  2) DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD \"$name\""
            fi
            exit 0
        fi
        [[ $FAIL != missing ]] || exit 0
        echo "  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA \"$SIGNER\""
        if [[ $FAIL == ambiguous ]]; then
            echo "  2) BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB \"$SIGNER\""
        fi ;;
    lipo)
        if [[ $1 == -create ]]; then
            printf binary > "${@[-1]}"
        elif [[ $FAIL == thin && "$*" == *GariHelper* ]]; then
            echo arm64
        else
            echo "x86_64 arm64"
        fi ;;
    codesign)
        file=${@[-1]}
        [[ -e $file ]] || exit 1
        if [[ "$*" == *--sign* ]]; then
            [[ $FAIL != signing ]] || exit 2
        elif [[ "$*" == *--verify* ]]; then
            [[ $FAIL != signature ]] || exit 3
            [[ $FAIL != final || $file != *.dmg || $(cat "$file") != reviewed+ticket ]] || exit 4
        elif [[ "$*" == *--entitlements* && $FAIL == entitlements ]]; then
            echo '<plist><dict><key>debug</key><true/></dict></plist>'
        else
            id=work.cleah.Gari
            [[ $file != *GariHelper ]] || id+=.helper
            [[ $file != *.dmg ]] || id+=.dmg
            echo "Identifier=$id" >&2
            echo "Authority=$SIGNER" >&2
            if [[ "$*" == *arm64* ]]; then
                echo CDHash=1111111111111111111111111111111111111111 >&2
            else
                echo CDHash=2222222222222222222222222222222222222222 >&2
            fi
            if [[ $FAIL == team && $file == *GariHelper ]]; then
                echo TeamIdentifier=OTHER12345 >&2
            else
                echo TeamIdentifier=ABCDE12345 >&2
            fi
            [[ $FAIL == timestamp ]] || echo 'Timestamp=May 1, 2026' >&2
            [[ $FAIL == runtime ]] || echo 'CodeDirectory v=20500 flags=0x10000(runtime)' >&2
        fi ;;
    pkgbuild)
        [[ $FAIL != build_package ]] || exit 1
        # Assemble an unsigned, inert fixture with the same payload and destination.
        args=()
        while (( $# )); do
            case $1 in
                --sign) shift 2 ;;
                --timestamp*) shift ;;
                *) args+=("$1"); shift ;;
            esac
        done
        /usr/bin/pkgbuild "${args[@]}" ;;
    pkgutil)
        if [[ $1 == --check-signature ]]; then
            [[ $FAIL != unsigned_package ]] || exit 1
            name=$INSTALLER
            [[ $FAIL != wrong_signer ]] || name=${name/ABCDE12345/ZZZZZ12345}
            echo "   Status: signed by a developer certificate issued by Apple for distribution"
            [[ $FAIL == no_package_timestamp ]] || echo "   Signed with a trusted timestamp on: 2026-12-01"
            echo "   Certificate Chain:"
            echo "    1. $name"
        else
            /usr/sbin/pkgutil "$@"
            if [[ $1 == --expand-full ]]; then
                case $FAIL in
                    extra_payload) touch "$3/Payload/extra" ;;
                    wrong_payload) printf changed > "$3/Payload/work.cleah.Gari.helper" ;;
                    scripts) mkdir "$3/Scripts" ;;
                    wrong_destination) sed -i '' 's,PrivilegedHelperTools,Other,g' "$3/PackageInfo" ;;
                esac
            fi
        fi ;;
    hdiutil)
        case $1 in
            create) printf reviewed > "${@[-1]}" ;;
            imageinfo) echo '{"Format":"UDZO"}' ;;
            attach)
                while [[ $1 != -mountpoint ]]; do shift; done
                cp -R "$FIXTURE/volume/." "$2/"
                package="$2/Gari.app/Contents/Resources/Gari Admin Helper.pkg"
                case $FAIL in
                    contents) rm "$2/Gari.app/Contents/MacOS/GariHelper" ;;
                    no_package) rm "$package" ;;
                    changed_package) printf changed >> "$package" ;;
                    outside_package) cp "$package" "$2/extra.pkg" ;;
                esac ;;
            detach) : ;;
        esac ;;
    xcrun)
        case "$1 $2" in
            "notarytool submit")
                [[ $(cat "$3") == reviewed ]] || exit 5
                [[ $FAIL != unavailable ]] || exit 6
                echo "{\"id\":\"$SUBMISSION\"}" ;;
            "notarytool wait")
                [[ $3 == "$SUBMISSION" ]] || exit 7
                state=Accepted
                case $FAIL in
                    rejected) state=Invalid ;;
                    pending) state="In Progress" ;;
                    interrupted) exit 130 ;;
                esac
                echo "{\"id\":\"$SUBMISSION\",\"status\":\"$state\"}" ;;
            "stapler staple")
                [[ $FAIL != staple ]] || exit 8
                printf +ticket >> "$3" ;;
            "stapler validate") [[ $FAIL != validate ]] || exit 9 ;;
            "--find "*) echo "$FIXTURE/tools/xcrun" ;;
            *) exit 10 ;;
        esac ;;
    spctl)
        [[ $FAIL != gatekeeper ]] || exit 11
        [[ $FAIL != install_gatekeeper || "$*" != *"--type install"* ]] || exit 12 ;;
esac
'''


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="Gari test ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        scripts = self.root / "scripts"
        scripts.mkdir()
        for name in ("bundle.sh", "release.sh"):
            source = Path(__file__).with_name(name)
            if source.exists():
                shutil.copy(source, scripts)
        tools = self.root / "tools"
        tools.mkdir()
        for name in "swift sips iconutil security lipo codesign hdiutil xcrun spctl pkgbuild pkgutil".split():
            tool = tools / name
            tool.write_text(TOOLS)
            tool.chmod(0o755)
        for name in ("LICENSE", "BRANDING.md", "Resources/AppIcon.png", "bin/Gari", "bin/GariHelper"):
            file = self.root / name
            file.parent.mkdir(exist_ok=True)
            file.touch()
        self.dmg = self.root / "reviewed.dmg"
        self.dmg.write_bytes(b"reviewed")
        self.command("bundle.sh")
        volume = self.root / "volume"
        volume.mkdir()
        shutil.copytree(self.root / "build/Gari.app", volume / "Gari.app")
        (volume / "Applications").symlink_to("/Applications")
        contents = volume / "Gari.app/Contents"
        payload = self.root / "payload"
        payload.mkdir()
        helper = payload / "work.cleah.Gari.helper"
        helper.write_bytes(b"binary")
        helper.chmod(0o755)
        shutil.copy(helper, contents / "MacOS/GariHelper")
        package = contents / PACKAGE
        subprocess.run(["/usr/bin/pkgbuild", "--root", payload, "--install-location",
                        "/Library/PrivilegedHelperTools", "--identifier", helper.name,
                        "--ownership", "recommended", "--version", "1", package],
                       stdout=subprocess.DEVNULL, check=True)
        info = contents / "Info.plist"
        fields = plistlib.loads(info.read_bytes())
        fields.update(GariHelperArm64="1" * 40, GariHelperX86_64="2" * 40,
                      GariInstallerSigner=INSTALLER, GariInstallerSHA256=hashlib.sha256(package.read_bytes()).hexdigest())
        info.write_bytes(plistlib.dumps(fields))

    def command(self, *args, failure="", success=True):
        log = self.root / "calls"
        log.write_text("")
        (self.root / "bindings").write_bytes(b"")
        result = subprocess.run(
            ["./scripts/" + args[0], *args[1:]], cwd=self.root, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            env=dict(PATH=f"{self.root}/tools:/usr/bin:/bin", FIXTURE=str(self.root),
                     SIGNER=IDENTITY, APP_IDENTITY=IDENTITY, SIGNING_MODE="release",
                     INSTALLER=INSTALLER, SUBMISSION=SUBMISSION, FAIL=failure),
        )
        self.assertEqual(result.returncode == 0, success, result.stdout)
        self.assertTrue(result.stdout.strip(), args)
        return result.stdout, log.read_text().splitlines()

    def test_development_bundle(self):
        _, calls = self.command("bundle.sh")
        signatures = [line for line in calls if line.startswith("codesign ") and "--sign " in line]
        self.assertEqual(len(signatures), 2)
        self.assertIn("work.cleah.Gari.helper", signatures[0])
        self.assertTrue(signatures[1].endswith("build/Gari.app"))
        for line in signatures:
            self.assertIn("--sign - ", line)
            self.assertIn("--options runtime", line)
        self.check_binding(calls, signatures, b"local:", b"", 1)
        self.assertFalse(any(line.startswith(("security ", "xcrun ", "hdiutil ", "pkgbuild ")) for line in calls))
        self.assertFalse((self.root / "build/Gari.app/Contents" / PACKAGE).exists())

    def check_binding(self, calls, signatures, kind, helper, count):
        links = [line for line in calls if line.startswith("swift build") and "-sectcreate" in line]
        self.assertEqual(len(links), count)
        for line in links:
            self.assertIn("__TEXT -Xlinker __gari_helper", line)
            self.assertIn("--product Gari ", line)
            self.assertLess(calls.index(signatures[0]), calls.index(line))
            self.assertLess(calls.index(line), calls.index(signatures[1]))
        expected = kind + hashlib.sha256(helper).hexdigest().encode()
        self.assertEqual((self.root / "bindings").read_bytes(), expected * count)

    def test_prepare_release(self):
        cases = [
            ((IDENTITY,), ""), ((), "missing argument"), ((IDENTITY,), "missing"),
            ((IDENTITY,), "ambiguous"), (("Apple Development: Example",), "wrong"),
            ((IDENTITY,), "thin"), ((IDENTITY,), "signing"), ((IDENTITY,), "signature"),
            ((IDENTITY,), "team"), ((IDENTITY,), "runtime"), ((IDENTITY,), "timestamp"),
            ((IDENTITY,), "entitlements"), ((IDENTITY,), "contents"),
        ]
        for args, failure in cases:
            with self.subTest(failure=failure):
                output, calls = self.command("release.sh", "prepare", *args, failure=failure, success=not failure)
                self.assertFalse(any("notarytool submit" in line for line in calls))
                if failure:
                    self.assertNotIn(DIGEST, output)
                    continue
                self.assertIn(DIGEST, output)
                self.assertIn(IDENTITY, output)
                self.assertIn(INSTALLER, output)
                self.assertRegex(output, r"build/.*\.dmg")
                images = list((self.root / "build").rglob("*.dmg"))
                self.assertEqual([p.read_bytes() for p in images], [b"reviewed"])
                signatures = [line for line in calls if line.startswith("codesign ") and "--sign " in line]
                self.assertEqual(len(signatures), 3)
                for line, suffix, identifier in zip(signatures, ["GariHelper", "Gari.app", ".dmg"],
                                                    ["work.cleah.Gari.helper", "work.cleah.Gari", "work.cleah.Gari.dmg"]):
                    self.assertTrue(line.endswith(suffix))
                    self.assertIn(identifier, line)
                    self.assertIn("--timestamp", line)
                    self.assertNotIn("--sign - ", line)
                    if suffix != ".dmg":
                        self.assertIn("--options runtime", line)
                self.check_binding(calls, signatures, b"release:", b"binary", 2)
                self.assertTrue(any(line.startswith("hdiutil create ") and "UDZO" in line for line in calls))
                packages = [line for line in calls if line.startswith("pkgbuild ")]
                self.assertEqual(len(packages), 1)
                self.assertIn("--timestamp", packages[0])
                self.assertIn("--sign " + INSTALLER, packages[0])
                self.assertLess(calls.index(signatures[0]), calls.index(packages[0]))
                self.assertLess(calls.index(packages[0]), calls.index(signatures[1]))
                contents = images[0].parent / "volume/Gari.app/Contents"
                info = plistlib.loads((contents / "Info.plist").read_bytes())
                self.assertEqual(info["GariInstallerSHA256"], hashlib.sha256((contents / PACKAGE).read_bytes()).hexdigest())
                self.assertEqual(info["GariInstallerSigner"], INSTALLER)
                self.assertEqual(info["GariHelperArm64"], "1" * 40)
                self.assertEqual(info["GariHelperX86_64"], "2" * 40)

    def test_helper_installer(self):
        for failure in ("no_installer", "many_installers", "other_installer", "build_package"):
            with self.subTest(failure=failure):
                output, calls = self.command("release.sh", "prepare", IDENTITY, failure=failure, success=False)
                self.assertNotIn(DIGEST, output)
                self.assertFalse(any("notarytool submit" in line for line in calls))
        for failure in ("no_package", "changed_package", "unsigned_package", "wrong_signer",
                        "no_package_timestamp", "extra_payload", "wrong_payload", "wrong_destination",
                        "scripts", "outside_package", "install_gatekeeper"):
            with self.subTest(failure=failure):
                output, calls = self.command("release.sh", "notarize", self.dmg, DIGEST, PROFILE,
                                             failure=failure, success=False)
                self.assertNotIn(FINAL_DIGEST, output)
                self.assertEqual(sum("notarytool submit" in line for line in calls),
                                 1 if failure == "install_gatekeeper" else 0)

    def test_notarize_release(self):
        args = (self.dmg, DIGEST, PROFILE)
        # Failure, arguments, submissions, staples.
        cases = [
            ("missing argument", args[:2], 0, 0), ("changed", (self.dmg, "0" * 64, PROFILE), 0, 0),
            ("signature", args, 0, 0), ("", args, 1, 1),
            ("rejected", args, 1, 0), ("pending", args, 1, 0), ("interrupted", args, 1, 0),
            ("unavailable", args, 1, 0), ("staple", args, 1, 1), ("validate", args, 1, 1),
            ("final", args, 1, 1), ("gatekeeper", args, 1, 1),
        ]
        for failure, inputs, submissions, staples in cases:
            with self.subTest(failure=failure):
                self.dmg.write_bytes(b"reviewed")
                output, calls = self.command("release.sh", "notarize", *inputs, failure=failure, success=not failure)
                steps = [line for line in calls if line.startswith(("xcrun notarytool ", "xcrun stapler ", "spctl "))]
                self.assertEqual(sum("notarytool submit " in line for line in steps), submissions)
                self.assertEqual(sum("stapler staple " in line for line in steps), staples)
                if submissions and failure != "unavailable":
                    self.assertIn(SUBMISSION, output)
                    self.assertIn(PROFILE, steps[0])
                if failure in ("rejected", "pending", "interrupted"):
                    self.assertIn("notarytool info", output)
                    self.assertIn("notarytool log", output)
                if failure:
                    self.assertNotIn(FINAL_DIGEST, output)
                else:
                    self.assertIn(FINAL_DIGEST, output)
                    self.assertIn(".dmg", output)
                    self.assertEqual([s.split()[2] for s in steps if s.startswith("xcrun ")],
                                     ["submit", "wait", "staple", "validate"])
                    self.assertTrue(steps[-1].startswith("spctl "))
                    self.assertIn("Gari.app", steps[-1])
                    self.assertTrue(any("--type install" in step and step.endswith(PACKAGE) for step in steps))


if __name__ == "__main__":
    unittest.main()
