# Modernization decision log

## 2026-12-08: baseline and research

- Started `modern-simple-wol` from this repository's `main`. Preserve existing
  device data and Android/iOS support rather than switching wholesale to a
  fork that drops a platform or changes the application identity.
- Reviewed upstream pull requests. Adopted the clearer packet terminology and
  grammar proposed in [upstream #24](https://github.com/herzhenr/simple-wake-on-lan/pull/24)
  and [#34](https://github.com/herzhenr/simple-wake-on-lan/pull/34).
- Added the Simplified Chinese translation from
  [Noly1990's fork](https://github.com/Noly1990/simple-wake-on-lan/blob/41be82d83b188875eb266f8a0c5fb49cf4df4725/lib/l10n/app_zh.arb),
  adapted to the current English message keys and placeholders. The app uses
  generated supported locales, and Chinese is registered in the iOS project.
  The translation still needs native-language and on-device review.
- The upstream fork list contains 35 repositories, including this one. Default
  branches were compared with upstream; most contain no independent changes.
  All listed external forks' non-default branches and pull requests were also
  enumerated. The distinct non-default branches contained only the already
  reviewed wording proposal and dependency/CI work; the three fork pull
  requests were closed and did not add features. Private or unlisted forks
  cannot be assessed through this inventory.
  Active forks worth further review include
  [lcdss/swol](https://github.com/lcdss/swol) (robustness, hostname support and
  tests), [bscheffbuch/simple-wake-on-lan](https://github.com/bscheffbuch/simple-wake-on-lan)
  (Tailscale integration), and
  [mrl808/simple-wake-on-lan](https://github.com/mrl808/simple-wake-on-lan)
  (iOS widget). These are candidates, not claims that their implementations
  are production-ready or already included.
- Avoid importing a whole fork solely because it is newer: for example,
  lcdss/swol removes iOS support, while other forks contain personal server
  dependencies, app-ID changes or build-only experiments.
- Reviewed all 11 branches in this repository. Their tips are included in
  `integration`, although several test-only diagnostics and MAC discovery
  experiments were later removed. Merged the cleaned-up discovery, device-name
  lookup and test-build work from `integration` rather than reviving those
  experiments. The socket scan can miss devices that filter TCP, so improving
  its coverage and checking real Android/iOS networks remain important.
- For future targeted ports, lcdss's
  [wake-dialog lifecycle fix](https://github.com/lcdss/swol/commit/5daadda2c)
  is particularly valuable: rebuilding the dialog can otherwise resend
  packets. Its hostname and discovery fixes are also useful references, but
  depend on wider refactoring and need adaptation and tests rather than a
  blind cherry-pick.

## 2026-12-08: safety and wake improvements

- Adapted the intent of lcdss's
  [import/export fixes](https://github.com/lcdss/swol/commit/f269edebec03b4eaa8a2010f35821de0be5d95c7):
  writes now use a flushed temporary file and atomic replacement, imports do
  not race a deletion, an empty export is valid JSON, and read/write errors
  are surfaced instead of silently appearing as an empty device list.
- Fixed a separate data-loss bug present in both forks: editing or deleting a
  filtered device now preserves hidden devices. Forms wait for persistence
  before closing and show write failures.
- Adapted lcdss's wake-dialog lifecycle fix so a UI rebuild does not restart
  the wake operation. Send failures no longer proceed as if sending succeeded.
- Added MAC entry normalization for colon, hyphen, dotted and compact formats,
  based on lcdss's
  [formatter improvements](https://github.com/lcdss/swol/commit/aff865f221b8448c9716674a2264d69400ebe311).
  Existing imported devices in those formats are normalized when waking too.
- Added focused storage, form, MAC, wake-dialog and filtered-list tests; the
  previously commented-out test placeholders could not run and were removed.
- The project-pinned SDK and isolated Android build tools are now available.
  An arm64 debug APK built locally before merging the discovery branch; this
  is not a production-signed release or proof of behavior on real devices.

## Discovery and destination decisions

- Merged this repository's integration discovery changes, then added an Android
  ICMP fallback for hosts that do not answer TCP probes, with bounded
  concurrency, cancellation and visible scan errors. At this stage iOS remained
  TCP-only:
  the existing ping plugin creates persistent event-channel listeners per
  probe and cannot safely be used for a cancellable concurrent scan. This
  reduces iOS discovery coverage compared with the original ICMP scan and
  deserves a properly tested native replacement. A non-response is not proof
  that a device is offline.
- The scanner still covers only the Wi-Fi /24, even on larger subnets. Wake
  broadcasts instead use the actual local IPv4 subnet mask, including /23
  networks. Off-subnet or unknown-subnet targets receive direct packets only;
  the app explains when no directed broadcast was sent.
- Added IPv4 hostname validation and bounded DNS lookup, and normalized legacy
  MAC addresses before sending. Hostnames must resolve to IPv4; DNS-only or
  IPv6-only destinations cannot be woken using this path.
- Retained the pinned Flutter 3.10.5 rather than adopting lcdss's Android-only
  toolchain. A current Flutter migration also needs coordinated Android
  Gradle/Kotlin, iOS deployment target, localization and plugin changes; an
  iOS build cannot be verified on Linux.

## Decisions needing another opinion

- Whether Tailscale integration, native widgets or remote shutdown belong in
  this simple app. They introduce platform, service or credential-management
  obligations beyond the basic wake workflow.
- Whether discovery should scan beyond /24, and whether native iOS ICMP
  performs reliably across real devices and networks. Directed broadcasts
  address the reported
  [/23 wake failure](https://github.com/herzhenr/simple-wake-on-lan/issues/9),
  but still need real-network tests.
- Whether to modernize Flutter and all dependencies together. The lcdss fork
  upgrades aggressively but also drops iOS and changes Android identity and
  minimum version, so its build configuration cannot be adopted unchanged.

## Discovery performance

- Made ICMP fallback an opt-in Thorough discovery setting on Android and iOS,
  disabled by default. It can find ping-responsive devices missed by TCP, but
  adds a second scan. Android's fallback now runs in a background isolate;
  both platforms limit concurrency to 12 and throttle progress updates. The
  setting does not affect status checks.
- Replaced the unsafe iOS ping plugin approach with a bounded native ICMP
  implementation supporting per-probe cancellation and timeouts. Its
  real-network and permission behavior still needs physical iOS testing.
- Devices now appear by IP as soon as they respond. Reverse DNS, NetBIOS,
  mDNS, LLMNR and applicable Windows RPC name lookups start while discovery
  continues, with bounded DNS/RPC concurrency and generation-guarded results.

## Validation constraints

On the merged modernization tree, Flutter 3.10.5 passed all 65 tests and
static analysis, and produced an arm64 Android debug APK. This is not a
production-signed release. An iOS build was not possible on Linux. Physical
Android and iOS testing is still needed for discovery, wake, import/export and
both locales; automated tests cannot establish real-network behavior.
