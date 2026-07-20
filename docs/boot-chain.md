# Arduino UNO Q (ABX00162) — Qualcomm QRB2210 boot & flash reference

> Reverse-engineering reference for bare-metal / OS experiments on the
> applications processor (Cortex-A53). Based on the flasher source
> (`arduino-flasher-cli`), the Arduino UNO Q Debian image, and the Linux kernel
> tree with the board DTS (commit `3f745bc`).
>
> Every claim is sourced. Where static analysis is not conclusive, it says so
> explicitly ("uncertain").
>
> Parts have since been verified on the real board — and one core assumption was
> wrong. See §0 (corrected chain), §5.3 (mystery solved) and §9 (measurements).
> Where documentation and measurement disagree, measurement wins.

---

## 0. TL;DR — the chain in one line

**Corrected and verified on the board:** **U-Boot** sits between ABL and the ESP.
The first (static-only) version of this doc got that wrong.

```
PBL(ROM) -> XBL -> {QTEE/TZ, RPM, HYP, DEVCFG} -> ABL (Qualcomm UEFI)
        -> boot_a = U-BOOT          <- NOT a Linux kernel (this solves the "root=/dev/notreal" puzzle)
        -> U-Boot's EFI_LOADER (its UEFI implementation)
        -> ESP:\EFI\BOOT\BOOTAA64.EFI
             stock: systemd-boot 257 -> EFI-stub kernel + initrd -> Debian 13
             ours:  our own .efi
```

Evidence: `strings flash/boot.img` contains `u-boot-nodtb.bin` and
`Arduino SA,Imola`; the console reports `U-Boot 2026.01-rc3-g8008ca96a4dc`.

Flashing is over **Qualcomm EDL** (USB `05C6:9008`): first **Sahara** (loads the
Firehose programmer into RAM), then **Firehose** (writes the eMMC partitions).
Tool: `qdl` (upstream `linux-msm/qdl`).

---

## 1. Hardware overview

| Block | Part | Codename / compatible |
|---|---|---|
| SoC (AP) | Qualcomm **QRB2210** (QCM2290 family) | "Agatti" — `qcom,qrb2210`, `qcom,qcm2290` |
| CPU | 4x **Cortex-A53** | `arm,cortex-a53`, `arm,armv8-timer`, GICv3 |
| GPU | **Adreno A702** | `qcom,adreno-07000200` (+ `a702_zap.mbn`) |
| PMIC | **PM4125** (aka PM2250) | `pm4125.dtsi`, RPM regulators `qcom,rpm-pm2250-regulators` |
| RAM | LPDDR4X | regulators `pm4125_l2/l3/l6` |
| Storage | **eMMC** (HS400) | `qcom,qcm2290-sdhci`, `&sdhc_1` |
| WLAN/BT | **WCN3990/3988** | `qcom,wcn3990-wifi` (ath10k_snoc), BT `qcom,wcn3988-bt` |
| USB-C/DP | **Analogix ANX7625** DP bridge | `analogix,anx7625` on `&i2c1` |
| Co-MCU | **STM32U585** | `&spi5 -> arduino,unoq-mcu` |

The board codename is **"Imola"** (`arduino,imola`); nearly all board files are
named `qrb2210-arduino-imola*`.

---

## 2. Flash protocol (provisioning over USB)

### 2.1 What the host shows

`Qualcomm CDMA Technologies MSM QUSB_BULK_CID:0420_SN:<serial>`, or on Windows
`USB\VID_05C6&PID_9008` (`arduino-flasher-cli/.../drivers/src/unoq.inf`).

**`05C6:9008`** is the canonical **Qualcomm HS-USB QDLoader 9008** — **EDL mode**
(Emergency Download). The `SN:<serial>` is the per-device serial the flasher
passes to `qdl` as `--serial`.

### 2.2 Two-phase protocol: Sahara -> Firehose

The flasher bundles a statically linked **`qdl`** (from `linux-msm/qdl`). `qdl`
implements the two standard Qualcomm protocols:

1. **Sahara** (USB bulk): the PBL/EDL stub in the SoC ROM speaks Sahara. `qdl`
   uses it to load the **Firehose programmer** `prog_firehose_ddr.elf` (a signed
   ELF that runs in DDR) into memory and start it. The file lives in `flash/`.
2. **Firehose** (XML, same USB link): the running programmer takes commands —
   `program`, `read`, `patch`, `configure` (storage = `emmc`). Commands come from
   `rawprogram0.xml` / `patch0.xml`.

### 2.3 The exact flasher flow

```
# 1) read the board GPT (detect size + image version)
qdl --storage emmc prog_firehose_ddr.elf read.xml
#   read.xml reads 21 sectors from sector 0 -> the primary GPT
#   boardSize = (LastLBA+1) * 512

# 2) flash the whole board
qdl --allow-missing --storage emmc \
    prog_firehose_ddr.elf rawprogram0.xml patch0.xml [--serial <hex>]
```

* Runs in the `flash/` directory because `rawprogram0.xml` uses relative paths
  (e.g. `../disk-sdcard.img.root`).
* `--allow-missing`: entries with an empty `filename=""` are skipped (many slots
  are only created, not written).

### 2.4 GPT manipulation at flash time

* **`patch0.xml`** contains no firmware, only GPT "patches": after writing, the
  last partition (`userdata`, #69) is stretched to the real disk size and all GPT
  CRC32/header fields (primary + backup) are recomputed. The same image fits both
  16 GB and 32 GB eMMC.
* **Root resize / user preservation**: the flasher can grow `rootfs` in
  `gpt_main0.bin` and move `userdata`. An "R0" image is detected at
  `PartitionCount==73 && Header.NumPartitions==76` and does not support data
  preservation.

### 2.5 Where the image comes from

`flash latest` downloads a ZIP from **`downloads.arduino.cc`**, unpacked to
`flash/` + `disk-sdcard.img.{esp,root,home}`.

---

## 3. Partition layout (A/B scheme)

From `flash/rawprogram0.xml` (physical partition 0 = eMMC). Order = boot order of
the firmware stages. `_a`/`_b` = A/B slots (seamless update).

| Label | File | Role |
|---|---|---|
| `xbl_a/b` | `xbl.elf` | **XBL** — 2nd-stage bootloader (after PBL) |
| `xbl_config_a/b` | `xbl_feature_config.elf` | XBL feature config |
| `tz_a/b` | `tz.mbn` | **QTEE / TrustZone** (EL3 secure monitor) |
| `rpm_a/b` | `rpm.mbn` | **RPM** — resource & power manager (Cortex-M3) |
| `hyp_a/b` | `hyp.mbn` | **Hypervisor** (QHEE, EL2) |
| `boot_a/b` | `boot.img` | **U-Boot** in an Android boot-image wrapper (§5.3) |
| `uefi_a/b` | (empty) | UEFI reserve (firmware is in `abl`/`imagefv`) |
| `uefi_dtb_a/b` | (empty) | DTB slot (empty in the shipped image!) |
| `keymaster_a/b` | `km4.mbn` | Keymaster TA (Android crypto) |
| `abl_a/b` | `abl.elf` | **ABL** = Qualcomm UEFI bootloader |
| `imagefv_a/b` | `imagefv.elf` | UEFI firmware volume (DXE) |
| `uefisecapp_a/b` | `uefi_sec.mbn` | UEFI secure app |
| `devcfg_a/b` | `devcfg.mbn` | Device config (TZ) |
| `featenabler_a/b` | `featenabler.mbn` | Feature enabler (TZ) |
| `qupfw_a/b` | `qupv3fw.elf` | **QUP v3 firmware** (serial-engine uC) |
| `multiimgoem_a/b` | `multi_image.mbn` | Multi-image (splash/OEM) |
| `storsec` | `storsec.mbn` | Storage security |
| `misc`, `misc_boot` | zeros | A/B & boot-control metadata |
| `persist`, `frp`, `devinfo`, `modemst1/2`, `fsg` … | — | Standard Qualcomm slots |
| **`efi`** | `../disk-sdcard.img.esp` | **ESP** (FAT) — systemd-boot + kernel |
| **`rootfs`** | `../disk-sdcard.img.root` | Debian root (ext4, ~7.5 GB) |
| **`userdata`** | `../disk-sdcard.img.home` | `/home` (stretched to fill the disk) |
| `PrimaryGPT` / `BackupGPT` | `gpt_main0.bin` / `gpt_backup0.bin` | GPT |

`cdt.bin` (magic `CDT\0`) is the **Configuration Data Table**: board/DDR
parameters XBL reads during DDR training.

---

## 4. Boot flow on power-on / reboot

The A53 side boots as a classic **Qualcomm secure-boot chain**. Each stage
authenticates the next (hash chain, anchored in QFPROM fuses).

```
1. PBL (Primary Boot Loader, SoC mask ROM)
   - checks boot config (eMMC vs USB-EDL)
   - loads & authenticates XBL from xbl_a
   - no valid XBL / forced -> falls back to EDL (05C6:9008)

2. XBL (xbl.elf) — eXtensible Boot Loader
   - DDR init/training (uses cdt.bin)
   - loads & starts the parallel subsystems:
       tz.mbn  -> QTEE  (EL3 secure monitor / TrustZone)
       rpm.mbn -> RPM   (Cortex-M3: clocks/PMIC/power)
       hyp.mbn -> QHEE  (EL2 hypervisor)
       devcfg / featenabler / storsec (TZ config)
   - loads ABL

3. ABL (abl.elf) + imagefv.elf = Qualcomm UEFI (edk2/LittleKernel)
   - UEFI DXE from imagefv, secure app uefi_sec.mbn
   - splash, fastboot, volume-key menu
   - Boot Device Selection: Vol-Up -> fastboot/EDL, else -> ESP boot option

4. ABL boots the A/B slot boot_a via the Android boot-image path
   ("Booting Into Mission Mode", 581632 bytes) -> this is U-BOOT
   ABL calls ExitBootServices and jumps into U-Boot

5. U-Boot 2026.01 (model "Arduino SA,Imola", 4 GiB DRAM)
   - own device tree, own drivers (MMC, GENI UART, watchdog)
   - carries a UEFI implementation (EFI_LOADER)
   - bootcmd = run do_boot -> "bootefi bootmgr"
   - SPACE during the 1 s autoboot -> U-Boot shell

6. U-Boot's UEFI loads \EFI\BOOT\BOOTAA64.EFI from the ESP
   stock = Debian shim -> systemd-boot (systemd-bootaa64.efi)
7. systemd-boot reads loader/loader.conf + loader/entries/*.conf
   - starts the EFI-stub kernel + initrd
8. Linux (EL1) -> initrd -> pivot to root=UUID=… -> systemd
```

**Reboot is identical** to power-on: the bootloader state lives entirely in eMMC.
`misc`/`misc_boot` hold the A/B boot-control flags ABL reads to pick slot _a or _b.

### 4.1 Firmware loaded later (by Linux)

These blobs are loaded not by the chain but by **Linux via remoteproc/PIL** —
relevant if an OS wants to bring these subsystems up itself:

| Firmware | Loaded by | DTS node |
|---|---|---|
| `qcom/qcm2290/adsp.mbn` | remoteproc (ADSP-PAS) | `&remoteproc_adsp` |
| `qcom/qcm2290/modem.mbn` | remoteproc (MPSS-PAS) | `&remoteproc_mpss` |
| `qcom/qcm2290/a702_zap.mbn` | GPU (zap shader, TZ) | `&gpu_zap_shader` |
| `qupv3fw.elf` | early (QUP SE uC) | QUP wrapper |
| ath10k `qcm2290` | WLAN driver | `&wifi` |

---

## 5. The OS bootloader in detail (ESP)

The part most relevant to an OS: **how the last stage starts the kernel.** All
from `disk-sdcard.img.esp` (FAT).

### 5.1 ESP file tree

```
EFI/BOOT/BOOTAA64.EFI            <- default boot (shim -> systemd-boot), 116 KB
EFI/systemd/systemd-bootaa64.efi <- systemd-boot 257 (aa64)
EFI/Linux/                       <- empty; reserved for UKIs
loader/loader.conf
loader/entries/…-7.0.0-….conf    <- Boot Loader Spec Type #1
<machine-id>/7.0.0-…/linux              <- arm64 kernel image (PE "MZ", EFI-stub, ~15 MB)
<machine-id>/7.0.0-…/initrd.img-…       (~16 MB)
dtb/qcom/qrb2210-arduino-imola*.dtb / *.dtbo  <- board DTB + overlays
```

### 5.2 Loader configuration (verbatim)

`loader/loader.conf`:
```
#timeout 3
#console-mode keep
default <machine-id>-*
```

`loader/entries/…-7.0.0-….conf` (Boot Loader Spec **Type #1**):
```
title      Debian GNU/Linux 13 (trixie)
version    7.0.0-g122c2c22d838
options    root=UUID=<root-uuid> clk_ignore_unused pd_ignore_unused audit=0 \
           deferred_probe_timeout=30 systemd.machine_id=<machine-id>
linux      /<machine-id>/7.0.0-…/linux
initrd     /<machine-id>/7.0.0-…/initrd.img-…
```

What the command line reveals:
* `root=UUID=…` — root is found by filesystem UUID, not a fixed `/dev/mmcblk…`;
  the initrd does the `switch_root`.
* `clk_ignore_unused pd_ignore_unused` — typical of a not-fully-cleaned Qualcomm
  clock/power-domain setup; stops the kernel disabling "unused" clocks/domains the
  firmware still needs.
* `linux` is an **EFI-stub kernel** (header `MZ … zimg … gzip`), so systemd-boot
  calls it directly as an EFI application; no GRUB needed.

### 5.3 `boot.img` = U-Boot

`flash/boot.img` is an **Android boot image** (magic `ANDROID!`), "kernel" ~571 KB,
no ramdisk, cmdline `root=/dev/notreal`.

**The "kernel" inside is not Linux, it is U-Boot.** Evidence:
- `strings flash/boot.img` -> `u-boot-nodtb.bin`, `Arduino SA,Imola`,
  `u-boot,sysinfo-smbios`.
- The ABL log on the board: `Loading Image … Total Image Read size : 581632 Bytes`,
  `Booting Into Mission Mode` — immediately followed by `U-Boot 2026.01-rc3`.

That also explains the placeholder cmdline: **U-Boot ignores it** — it only exists
because ABL expects an Android boot image. The earlier "uncertain" guess (that ABL
went straight to the ESP) was **wrong**: ABL always boots `boot_a`, and it is
*U-Boot* that then loads the ESP over UEFI.

### 5.4 Where does the kernel get its DTB? (partly uncertain)

The BLS entry has no `devicetree` line, and the `uefi_dtb_a/b` partitions are
empty. So the arm64 EFI-stub kernel takes its FDT from the **firmware-provided**
device-tree table (UEFI installs an `EFI_DT_TABLE` configuration table). The
matching board DTB also sits as a file in the ESP under `dtb/qcom/`.

> **Uncertain:** whether (a) ABL/UEFI selects the DTB and passes it as an EFI
> config table, or (b) systemd-boot / the EFI-stub loads it from `\dtb\qcom\…`.
> Both mechanisms exist; which one applies here is not clear from the blobs alone.
> To verify on the running board: `cat /sys/firmware/devicetree/base/model` and
> `journalctl -b | grep -i -E 'dtb|devicetree|systemd-boot'`.

---

## 6. Device tree & driver mapping

Two levels: **SoC** (`agatti.dtsi`) and **board**
(`qrb2210-arduino-imola.dts`, commit `3f745bc`).

### 6.1 SoC blocks -> kernel drivers (from `agatti.dtsi`)

| Subsystem | DT `compatible` | Kernel driver |
|---|---|---|
| CPU cluster | `arm,cortex-a53`, `arm,psci-1.0` | PSCI, `qcom,qcm2290-cpufreq-hw` |
| Interrupts | `arm,gic-v3` | `irq-gic-v3` |
| Clocks (global) | `qcom,gcc-qcm2290` | `clk-qcm2290` (GCC) |
| Clocks (RPM) | `qcom,rpmcc-qcm2290` | `clk-smd-rpm` |
| Pinctrl/GPIO | `qcom,qcm2290-tlmm` | `pinctrl-qcm2290` (`&tlmm`) |
| Serial engines | `qcom,geni-se-qup` + `qcom,geni-{uart,i2c,spi}` | `qcom-geni-se` + `serial/i2c/spi-geni-qcom` |
| eMMC | `qcom,qcm2290-sdhci` | `sdhci-msm` |
| USB | `qcom,qcm2290-dwc3` + `snps,dwc3` | `dwc3-qcom` |
| GPU | `qcom,adreno-07000200` (A702) | `msm/adreno` |
| Secure monitor | `qcom,scm-qcm2290` | `qcom_scm` |
| Remote proc | `qcom,qcm2290-adsp-pas`, `-mpss-pas` | `qcom_q6v5_pas` |
| Watchdog | `qcom,apss-wdt-qcm2290` | `qcom-wdt` |
| Fuses | `qcom,qcm2290-qfprom` | `nvmem-qfprom` |

(Abbreviated; the full DTSI also covers display, DSI, camera, crypto, thermal,
interconnect, SMMU, PMIC bus, and the RPM/SMEM/SMP2P IPC blocks.)

### 6.2 Board peripherals (from `qrb2210-arduino-imola.dts`)

* **UART mapping** (`aliases`, `chosen`): `serial0=&uart4` -> **debug console**
  `qcom,geni-debug-uart`, `115200n8` (the port for bring-up, on the JCTL header).
  `serial1=&uart2`, `serial2=&uart3` (BT).
* **Bluetooth**: `&uart3` -> `qcom,wcn3988-bt`, enable GPIO `tlmm 87`, 3 Mbaud.
* **WLAN**: `&wifi` (WCN3990, `ath10k_snoc`),
  `qcom,ath10k-calibration-variant = "ArduinoImola"`.
* **eMMC**: `&sdhc_1`, `mmc-hs400-1_8v`, `non-removable`. (DTS note: `pm4125_l14`
  "Broken hardware, never turn it off!" — eMMC VCCQ must stay powered.)
* **USB-C / DisplayPort**: `&i2c1` -> `analogix,anx7625` (HDMI/DP bridge).
* **STM32 bridge**: `&spi5` -> `arduino,unoq-mcu` (the only Arduino-specific
  driver — Linux talks to the STM32U585 over SPI5).
* **LEDs** (`gpio-leds`, `&tlmm`): BT-blue, panic-red (`panic-indicator`),
  WLAN-green (trigger `phy0tx`), user RGB (red 41 / green 42 / blue 60).
* **Keys** (`gpio-keys`): Vol-Up `tlmm 96`, Vol-Down `tlmm 36` (both wakeup;
  Vol-Up is the path into fastboot/EDL).

### 6.3 Overlays (`.dtbo` in the ESP)

For accessories/carriers: cameras (IMX219 CSI0/CSI1), touch panels, USB-C
audio/video. Applied at runtime / over UEFI rather than baked in.

---

## 7. Ways to run your own (assembly) OS

Realistic order, least to most invasive:

1. **Safest — as a UEFI application / EFI-stub.** Replace the BLS `linux` file (or
   add a second `loader/entries/*.conf`) with your own **PE/EFI binary** (arm64,
   `MZ` header). You inherit DDR init, caches, clocks and a defined EL1/EL2 state
   from UEFI, and touch nothing in the secure chain. Ideal for an assembly OS: a
   minimal `.efi` that calls `ExitBootServices` and starts your kernel loop. No
   firmware re-flash — only the FAT ESP is written. **(This is what this repo does.)**
2. **A parallel BLS entry** instead of replacing: your own `…/mykernel.efi` + a
   `.conf`, point `default` at it, enable `timeout` — choose between Debian and
   your OS, keeping a way back.
3. **Overwrite `boot_a`** (Android slot): riskier, since ABL's use of it is only
   partly clear (§5.3). Only with a UART console + EDL recovery ready.
4. **Replace firmware stages (`xbl/tz/abl`)**: **not recommended** and out of
   scope here — the ESP route above already runs your own OS, so there is no
   upside. EDL (`05C6:9008`) stays in the SoC ROM as a recovery path.

**Always keep ready:**
* **UART debug** on `&uart4` / JCTL (115200 8N1) — your only view before any
  framebuffer.
* **EDL recovery**: put the board into `05C6:9008` and restore stock Debian with
  the `flash/` directory + `qdl`.
* Back up the real GPT once (`qdl … read.xml`) before the first experiment.

---

## 8. Sources (local)

| Claim | File |
|---|---|
| EDL `05C6:9008` | `arduino-flasher-cli/.../drivers/src/unoq.inf` |
| qdl call, GPT read, resize | `arduino-flasher-cli/internal/updater/flasher.go` |
| Partition list, A/B, chain blobs | `.../flash/rawprogram0.xml` |
| GPT patches/CRC | `.../flash/patch0.xml` |
| ESP: systemd-boot 257, shim | `.../disk-sdcard.img.esp` |
| Kernel version, cmdline, root=UUID | ESP `loader/entries/…-7.0.0-….conf` |
| `boot.img` = ANDROID!, `root=/dev/notreal` | `.../flash/boot.img` (header) |
| Board peripherals & drivers | `linux/arch/arm64/boot/dts/qcom/qrb2210-arduino-imola.dts` |
| SoC blocks/compatibles | `linux/arch/arm64/boot/dts/qcom/agatti.dtsi` |
| Board commit | `3f745bc` "arm64: dts: qcom: qrb2210: add dts for Arduino unoq" |

### External references
* `linux-msm/qdl` — Sahara/Firehose implementation
* Boot Loader Specification (Type #1) — uapi-group.org / systemd `loader/entries`
* systemd-boot(7), `bootctl(1)`
* docs.arduino.cc/tutorials/uno-q/update-image/ (official flashing guide)

---

## 9. Measurements from the real board

Everything here is **empirical** — read over serial (SE4/GENI, 115200 8N1) or via
EDL/Firehose. Where it contradicts §1–§8, this section wins.

### 9.1 Chip & board identity (from the PBL/SBL1 log)
```
QC_IMAGE_VERSION_STRING = BOOT.XF.4.1.2-00023-KAMORTALAZ-5
IMAGE_VARIANT_STRING    = AgattiPkgLAA          (Agatti = QCM2290/QRB2210)
Chip Name  = QRB_AGATTI , Chip Ver = 1.0 , Platform = IOT
Serial Number = <serial>   JTAG ID = 0x001C80E1   OEM ID = 0x00000000
Core 0 Frequency = 1305 MHz , PBL freq = 600 MHz , Boot Interface: eMMC
UEFI (ABL) Ver = 5.0.250619.BOOT.XF.4.1.2-00023-KAMORTALAZ-5
```

### 9.2 Secure Boot: **OFF** — three independent sources
| Source | Statement |
|---|---|
| PBL/SBL1 log (authoritative) | `S - Secure Boot: Off` |
| ABL verified-boot log | `VB: Non-secure device: Security State: (0xF3F)`, `verification skipped for debug builds` |
| Static analysis | Firehose programmer's OEM chain uses **test keys** ("Generated Test Root CA"), `devinfo` `is_unlocked=1`, `secdata` empty, `OEM ID = 0` |

-> **Unsigned code runs.** No crypto break needed (and it would be hopeless: the
signatures are ECDSA P-384/SHA-384).

### 9.3 eMMC / partitions (read over Firehose)
31.3 GB (61,071,360 sectors), 69 partitions. Of the 35 partitions the Arduino
image does *not* write, almost all are empty — real data only in `ddr_a` (DDR
calibration, board-specific, irreplaceable) and `devinfo`. Backup + method live in
`board-backup/` (kept local, not in this repo).

### 9.4 U-Boot environment (the key variables)
```
board=arduino-imola   soc=qrb2210   boot_source=ABL
bootcmd = run do_boot
do_boot = run cap_update; run cap_cleanup; bootefi bootmgr   <- how the ESP boots
loadaddr=0x10a400000  fdtfile=qcom/qrb2210-arduino-imola.dtb
```
**Trap:** in U-Boot commands the partition number is **hex**, but in `mmc part`
it is decimal. The ESP (dec 67) is addressed as **`mmc 0:43`** (confirmed by
Arduino's own `cap_update=… mmc 0:43 EFI/UpdateCapsule`).

### 9.5 GENI UART (the console) — own driver
Base **`0x04A90000`** (`uart4`/SE4, `qcom,geni-uart`). U-Boot/UEFI already
configures it — to send, the command sequence is enough:

| Step | Register | Value |
|---|---|---|
| 1. announce length | `SE_UART_TX_TRANS_LEN` `0x270` | byte count (e.g. 1) |
| 2. start command | `SE_GENI_M_CMD0` `0x600` | `UART_START_TX(1) << 27` |
| 3. supply data | `SE_GENI_TX_FIFOn` `0x700` | the byte |
| 4. wait | `SE_GENI_M_IRQ_STATUS` `0x610` | until bit 0 (`M_CMD_DONE`) |
| 5. clear | `SE_GENI_M_IRQ_CLEAR` `0x618` | bit 0 |

Implementation: `src/geni.S`.

### 9.6 Watchdog — important for your own code
`watchdog@f017000`, **30 s timeout**, fed by U-Boot every 1000 ms. **After
`ExitBootServices` nobody feeds it** -> the board resets itself after ~30 s (the
PBL log reappears). Long-running code must **feed or disable** it. This OS feeds it
from the timer IRQ (`src/wdt.S`, `src/irq.S`).

### 9.7 Getting your own code onto the board — two ways
See [board-flashing.md](board-flashing.md). The fast dev loop is `loady` + YMODEM
in RAM (non-destructive); the persistent install writes the ESP over Firehose and
is reversible.

### 9.8 Serial access (hardware note)
SE4 is the system console and runs at **1.8 V** I/O. Common adapters (Pico, ESP32,
Arduino) are 3.3 V:
- Board-TX -> adapter-RX: fine directly (1.8 V into a 3.3 V input is harmless).
- Adapter-TX -> board-RX: **needs a divider** (e.g. 1k/1k -> ~1.65 V), or 3.3 V
  sits on a 1.8 V pin.
