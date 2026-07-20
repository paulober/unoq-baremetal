# Read-only board analysis (state + method)

Read-only throughout. Nothing was written and no fuse was burned. The binary
dumps themselves are kept local, not in this repo — this is the method and the
findings.

## 1. The `qdl` tool — provenance (reproducible)

No download needed: `qdl` is **embedded** in the built flasher binary
`arduino-flasher-cli` (a Go binary using `go:embed`). Extracted like this:

1. Searched for the Mach-O magic (`CF FA ED FE`) in the flasher -> two hits: `0x0`
   (the flasher itself) and **`0xc88400`** (the embedded qdl; the `sahara` string
   sits behind it at `0xd62fa3`).
2. Parsed the Mach-O header at `0xc88400`, and via the `LC_SEGMENT_64` and
   `LC_CODE_SIGNATURE` load commands determined the exact file size:
   **1,505,120 bytes** (including the code signature at off=1,475,184, size=29,936).
3. Cut that range out -> `qdl`, `chmod +x`, `xattr -c`.

Result: `qdl version v2.4-dirty`, runs (`otool -L`: only `libSystem`/`libobjc`,
i.e. static — no libusb problem). Matches the flasher's README (qdl from
`github.com/arduino/qdl-packing`, tag `v2.4-26`, based on `linux-msm/qdl`).

qdl capabilities (from its usage): XML `read`/`program`/`patch` **and** a raw
`read <address> <binary>` — so targeted read dumps are possible.

## 2. Firehose programmer signature (evidence)

`prog_firehose_ddr.elf` carries its certificate chains in the clear (DER X.509),
pulled out with a Python scan (DER `SEQUENCE 30 82 …`) + `openssl x509`. **All six
certificates: ECDSA on P-384, ecdsa-with-SHA384.**

Two chains (Qualcomm images are dual-signed):

| Chain | CNs (leaf -> root) |
|---|---|
| **QTI (Qualcomm, production)** | `CASS - SBL3` -> `XBL Sec Attestation Root CA 4 Sub CA 1` -> `XBL Sec Attestation Root CA 4` |
| **OEM** | `SecTools Test User` -> `Generated Test Attestation CA` -> `Generated Test Root CA` |

**Key finding:** the OEM side is signed with **test / default keys** ("Generated
Test Root CA"), not a provisioned production key — consistent with the
development configuration described in §4.

## 3. Board reads — DONE (read-only, EDL, SN <serial>)

qdl loaded the programmer over Sahara and read over Firehose. The GPT test read
was clean, then a full dump.

### eMMC / GPT
- **Size: 31.3 GB** (61,071,360 sectors) -> a 32 GB board. Disk GUID
  `<disk-guid>`.
- 69 partitions, layout exactly as `rawprogram0.xml`. `rootfs` 10.2 GB,
  `userdata` 18.6 GB.

### Backup
- **35 board-owned partitions read (~379 MB), in full.**
- Two copies: a pristine (read-only) set and a working set, each with SHA256 sums.

### Fill state (surprisingly empty = fresh / factory)
Almost all board-owned partitions are **fully zeroed** (persist, modemst1/2, fsg,
splash, uefivarstore, secdata, keystore, frp, mdtp, rawdump, logdump, uefi_a/b …).
**Real data only in:**
- `_gpt_head.bin` — the GPT.
- **`ddr_a.bin`** — DDR training/calibration (board-specific). Irreplaceable, so
  backed up.
- **`devinfo.bin`** — a struct `ANDROID-BOOT!`; the `is_unlocked` flag right after
  the magic is **`0x01` -> bootloader UNLOCKED**.

> In practice there is almost no irreplaceable device data (essentially just the
> DDR calibration). The safety net is even thicker than expected.

## 4. Secure-boot state — read from read-only signals

Three independent, read-only signs point to a **permissive / dev configuration**:
1. **OEM signature with test keys** ("Generated Test Root CA", §2) — no provisioned
   production key.
2. **Bootloader unlocked** (`devinfo` `is_unlocked=1`).
3. **`secdata`/`keystore`/`frp` empty** — no secure-boot / rollback provisioning
   stored.

Together: OEM secure boot is very likely **not enforced**, consistent with the
board shipping as an open development platform.
