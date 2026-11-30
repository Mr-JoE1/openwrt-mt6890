# Contributing

Thanks for helping. This port keeps a strict evidence discipline because a wrong write bricks a slot.

## Before a PR

- One change per PR, with its reason and the evidence (log excerpt, test output, device output).
- Shell that runs on the device is **POSIX sh** (BusyBox ash). Host tooling is Python 3 stdlib. No bashisms on the device.
- Every package has a mocked test suite under `package/mt6890-*/tests/` and the scripts under `scripts/tests/`; add or
  extend a case for what you change, and run the suite — it must stay at 0 failed.
- Never commit vendor binaries, serials, IMEI/IMSI/ICCID, APNs, MAC addresses, Wi-Fi keys or anything from your own
  unit. `scripts/publish-feed.py` and the image audit refuse vendor artefacts; reviewers grep for the rest.

## What makes a change releasable

1. mocked tests green → 2. `make package/install` clean → 3. image built, `scripts/verify-image.py` PASS →
4. flashed to the idle slot → 5. `scripts/device-validate.sh` **0 failed** → 6. cold power cycle → 7. tag, release, feed.

## Other devices

Other MT6890 / T750 units (Quectel RG500L lineage) share the design. Open an issue with `cat /proc/mtd`, `uname -a`,
`cat /etc/openwrt_release` and `ubinfo -a` from the stock firmware; do not attach partition dumps publicly.
