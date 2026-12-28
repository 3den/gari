# Review, sign and notarize Gari

**Status:** Partial: Paid enrollment declined. Signing is paused until Developer ID access is available at no cost.

## Goal

Assess installation risks and prepare a Developer ID signed, Apple-notarized DMG for direct download. Verify the exact candidate before recommending distribution.

## Read first

- [Architecture map](../architecture/project.md#documentation-map), [glossary](../architecture/project.md#glossary), [commands](../architecture/project.md#commands), [components](../architecture/project.md#components), [interactions](../architecture/project.md#interactions), [known gaps](../architecture/project.md#known-gaps) and [roadmap](../architecture/project.md#roadmap).
- [Safety rules](../architecture/project.md#safety-rules), [Trash move](../architecture/project.md#trash-move), [admin mode](../architecture/project.md#admin-mode) and [Time Machine exclusions](../architecture/project.md#time-machine-exclusions).
- [Direct distribution](../architecture/project.md#direct-distribution), [original substitution threat](04.1-protect-helper-launch.md#goal), [helper trust](../../Sources/GariCore/HelperTrust.swift), [session launch](../../Sources/GariCore/HelperProcess.swift), [release commands](../../scripts/release.sh) and [offline release tests](../../scripts/test_release.py).
- [Download](../../README.md#download), [package](../../Package.swift), [bundling](../../scripts/bundle.sh), [app and helper](../../Sources/) and [packaging instructions](../../AGENTS.md#precedence).
- Apple’s [warnings](https://support.apple.com/en-us/102445), [signing order](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac), [disk images](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

## Behavior

R1. Local builds stay ad hoc and only explicit release preparation produces a Developer ID candidate.

| Command | Expected result |
| --- | --- |
| `scripts/bundle.sh` even with release credentials available | Ad hoc `build/Gari.app` with its helper bound to the running app for Admin Mode, without installer, credentials or submission. |
| `scripts/release.sh prepare IDENTITY` with a valid Developer ID Application identity and one Developer ID Installer identity on the same team | Print both signers, the path and SHA-256 of a verified universal DMG under `build/`. Only Gari and the Applications link appear on the image. The signed helper installer is inside Gari. Stop before submission. |
| Missing, ambiguous or wrong identity of either kind, missing architecture, packaging, signing or verification error | Exit nonzero with the cause. Never fall back to ad hoc or report a candidate. |

R2. `scripts/release.sh notarize DMG SHA256 PROFILE` submits only the reviewed image and reports success only after validation.

| Input or outcome | Expected result |
| --- | --- |
| Missing argument, changed digest, invalid signature, missing or altered installer, incorrect payload or extra installer beside the app | Fail before upload. |
| Apple accepts the exact DMG and all checks pass | Submit once, show submission ID, staple and validate the DMG, report its final path and new SHA-256. |
| Rejected, pending, interrupted or unavailable service | Exit nonzero without stapling. Show the status and how to check the submission or log when an ID exists. |
| Stapling, ticket validation or Gatekeeper assessment of the DMG, app or embedded installer fails | Exit nonzero, identify the failed check and withhold release approval. |

## Decisions

- Review the checkout, advertised release and new candidate separately. Distinguish Gatekeeper trust warnings, malware detections and unverified evidence.
- Review the helper binding, temporary launch, four privileged requests and embedded package. Report security blockers before signing. Stop real release work on unresolved blockers and continue independent local work.
- First launch of a downloaded copy remains unverified until the quarantined image passes the clean Mac check. Local Admin Mode needs no membership and establishes no distribution trust.
- Do not enroll in a paid membership. Keep Developer ID signing and notarization paused unless the owner confirms an eligible no-cost route and approves setup.
- **Planned stop for setup.** Guide the owner through [enrollment](https://developer.apple.com/programs/enroll/), [Keychain CSR](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/) and [Developer ID Application and Installer certificates](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) for the same team if needed. Confirm current cost and obtain approval before enrollment, identity creation or Keychain changes.
- Have the owner configure `xcrun notarytool store-credentials` interactively or reuse a profile. Accept only the public identity and profile name. Keep secrets out of chat, arguments, logs and files.
- Use SwiftPM and Command Line Tools for macOS 14+. Preflight `codesign`, `hdiutil`, `pkgbuild`, `pkgutil`, `lsbom`, `xmllint`, `notarytool` and `stapler`. Keep development builds independent of release setup.
- Sign `work.cleah.Gari.helper`, the script-free installer in `Contents/Resources/Gari Admin Helper.pkg`, then `work.cleah.Gari` and the read-only UDZO DMG in that order. Use secure timestamps, hardened runtime on both executables and a distinct DMG identifier.
- **Planned stop for upload.** Show the signed DMG path, hash, both signers and review findings. Wait for explicit owner approval for this exact outer DMG submission. A changed image needs fresh approval.
- Check the embedded installer as a release artifact without installing it. The owner authorizes Admin Mode in Gari once per session on the clean Mac.
- Test the commands offline with temporary fixtures and stand-in tools. Real Apple acceptance and a clean Mac test remain required for Done. Record unavailable prerequisites as blockers.

## Scope

In: Read-only safety review, owner setup guidance, local release commands, tests, architecture updates and a private candidate.

Out: Runtime fixes, changes to permissions or safety rules, security overrides, third-party sample uploads, CI, publishing, tags and changes to public download claims.

Reuse: Existing bundle assembly, identifiers, resources, license, branding, version, embedded installer checks and protected session launch.
Remove: None.
Writes: `scripts/bundle.sh`, `scripts/release.sh`, `scripts/test_release.py`, `docs/architecture/project.md` and ignored build outputs.
Depends on: 04.1.

## Acceptance

- `scripts/test_release.py`
  - [x] R1: `test_development_bundle`
  - [x] R1: `test_prepare_release`
  - [x] R2: `test_notarize_release`
  - [x] R1, R2: `test_helper_installer`
- [x] Rank findings by impact with file and line evidence covering dependencies, data sent off-device, persistence, commands, passwords, helper trust, scans, Trash safeguards and backup changes. Compare the current download with its tag and published digest where available.
- [x] Run `swift build`, `scripts/test.sh`, `scripts/bundle.sh` and `python3 scripts/test_release.py`. Check failure paths, command order and absence of uploads during preparation.
- [x] Document setup, commands, approval points and recovery in the architecture reference. Update known gaps and roadmap only where verified. Run `python3 .agents/skills/architect/scripts/check_architecture.py docs/architecture/project.md`.
- [ ] Refresh the checkout review before signing. Trace the signed helper from the binding in each app architecture through the private temporary copy, execution and cleanup. Review password handling and all four privileged requests.
- [ ] Verify arm64 and x86_64 in the app and helper, matching Developer ID team, runtime flags, timestamps, entitlements, strict signatures and only Gari plus the Applications link visible on the DMG.
- [ ] Verify the real Installer signature and timestamp, sealed signer, package digest and both helper code hashes. Inspect the package without installing it. Confirm it contains only the exact signed helper for `/Library/PrivilegedHelperTools/work.cleah.Gari.helper`, root-owned with mode `0755`, without scripts or a persistent service.
- [ ] Confirm Apple returned `Accepted` for the approved image. Validate its stapled ticket, verify its signature and assess the DMG, enclosed app and embedded installer with Gatekeeper.
- [ ] On a clean Mac or VM, download the final DMG privately through a browser, confirm its hash and quarantine, drag Gari to Applications and launch with default protections. Use synthetic data only. Record OS, architecture and any alerts. A manual security override fails this check.
- [ ] After ejecting the DMG, verify standard mode and Admin Mode without separate setup, Terminal commands or manual configuration. Test cancellation, trust before the password field and at entry, one password per session, exit, cleanup and relaunch in standard mode. Confirm no helper installation or persistent service.
- [x] Report separate install recommendations, blockers, final digest and remaining uncertainty. Never guarantee zero antivirus alerts or assume signing remedies privileged code risks.
