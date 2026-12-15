# USB drive mode

`tools/usb-drive/usb-drive.sh` lets the phone show up on a computer as a USB
drive backed by a disk image (a FAT/exFAT image, a bootable ISO, ...). It needs
root (KernelSU or Magisk) and works with the stock LineageOS USB stack.

## Use

Copy the script to the phone once:

    adb push tools/usb-drive/usb-drive.sh /data/local/tmp/
    adb shell chmod 755 /data/local/tmp/usb-drive.sh

Then, as root:

    su -c /data/local/tmp/usb-drive.sh on /data/local/tmp/disk.img        # read-write drive
    su -c /data/local/tmp/usb-drive.sh on /data/media/0/linux.iso cdrom    # read-only CD-ROM (boot ISOs)
    su -c /data/local/tmp/usb-drive.sh on /data/local/tmp/disk.img ro      # read-only drive
    su -c /data/local/tmp/usb-drive.sh status
    su -c /data/local/tmp/usb-drive.sh off                                 # eject, back to MTP/adb

`on` and `off` continue in the background and log to
`/data/local/tmp/usb-drive.log`: the adb connection drops for a moment while
the phone re-enumerates on USB. `status` shows the last lines of that log.

Keep images under `/data` (`/data/local/tmp`, or `/data/media/0`, which is
your internal storage), not under the `/sdcard` view. Do not open the same
image on the phone while the computer uses it, and eject it on the computer
before `off`.

Make an empty 4 GB FAT image on a computer: `truncate -s 4G disk.img && mkfs.vfat disk.img`
(or `mkfs.exfat`), then `adb push disk.img /data/local/tmp/`.

## How it works

Android's USB settings have no mass storage mode, but the vendor USB init
script (`init.qcom.usb.rc`) still has a `mass_storage,adb` composition, and
init creates the `mass_storage.0` gadget function at boot. `on`:

1. saves the current USB mode (`sys.usb.config` and `svc usb getFunctions`),
2. ejects any image and sets `ro` / `cdrom` / `removable` on
   `/config/usb_gadget/g1/functions/mass_storage.0/lun.0` (they can only
   change while no image is attached),
3. attaches the image (`lun.0/file`),
4. switches `sys.usb.config` to `mass_storage,adb` (or `mass_storage` if adb
   was off), so the gadget is relinked with adb + the drive (VID 05C6,
   PID 9015) and the controller rebinds; adb comes back after a moment.
   With the USB gadget HAL `sys.usb.state` stays empty, so the script waits
   for `sys.usb.config` and a bound controller instead.

`off` ejects the image, puts the saved `sys.usb.config` back and then calls
`svc usb setFunctions` with the saved functions, so the framework and the USB
gadget HAL rebuild the normal configuration (MTP, file transfer, tethering).

## Limits

- The framework may re-apply its own USB functions when you replug the cable or
  pick another mode in the USB notification; that drops the drive. Run `on`
  again.
- `off` fails with "could not eject" while the computer still holds the
  medium locked: eject it on the computer first.
- One drive (lun.0). Images over 4 GB need exFAT or NTFS inside the image, not
  FAT32.
