### Nebula AnyKernel3 script for davinci (Mi 9T / Redmi K20)
# Overlay: build.yml and local-build.sh copy it over the pinned AnyKernel3 checkout
# (scripts/sources.lock ANYKERNEL3_REF) and fill in @NEBULA_ROM@; AK3's tools and
# core stay upstream, the flash steps are reviewed in this repo.
# Kernel-only flash: the ROM's ramdisk, dtb and dtbo stay byte-for-byte as they are.

# global properties
properties() { '
kernel.string=Nebula Kernel by Drsexo
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=davinci
device.name2=davinciin
supported.versions=15-17
supported.patchlevels=
supported.vendorpatchlevels=
'; }

# davinci is A-only (non-A/B), system-as-root, boot holds kernel + ramdisk + dtb
IS_SLOT_DEVICE=0;
BLOCK=/dev/block/bootdevice/by-name/boot;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import ak3 core functions
. tools/ak3-core.sh;

# ROM the zip was built for (CI writes it: lineageos|pixelos|derpfest|crdroid).
NEBULA_ROM=@NEBULA_ROM@;

# Kernels are built per ROM tree; a zip for another ROM may not boot. Warn only.
# DerpFest and crDroid build the lineage_davinci product, so the build flavor
# and fingerprint say "lineage" on three of the four ROMs, and PixelOS's says
# "aosp"; each ROM's own version props tell them apart (ro.crdroid.*,
# ro.derpfest.*, ro.custom.version=PixelOS_*, ro.lineage.version), and most
# of them live in /product/etc/build.prop. In recovery, getprop answers for
# the recovery, so read the ROM's build.prop files (AK3 has /system and
# /product mounted for its checks) and fall back to getprop in Android.
nebula_romname() {
  case $1 in
    lineageos) echo LineageOS;; pixelos) echo PixelOS;; derpfest) echo DerpFest;; crdroid) echo crDroid;;
  esac;
}
nebula_romcheck() {
  local props rom name romname;
  props=$(cat /system/build.prop /system/system/build.prop /system_root/system/build.prop \
            /product/etc/build.prop /system/product/etc/build.prop /system_root/system/product/etc/build.prop \
            2>/dev/null | grep -E '^(ro\.(crdroid|derpfest|lineage|custom)\.|net\.pixelos\.)');
  [ "$props" ] || props=$(getprop 2>/dev/null | grep -E '^\[(ro\.(crdroid|derpfest|lineage|custom)\.|net\.pixelos\.)' \
                            | sed 's/^\[\([^]]*\)\]: \[\(.*\)\]$/\1=\2/');
  case "$props" in
    *ro.crdroid.*) rom=crdroid;;
    *ro.derpfest.*) rom=derpfest;;
    *ro.custom.version=PixelOS*|*net.pixelos.*) rom=pixelos;;
    *ro.lineage.version=*) rom=lineageos;;
  esac;
  name=$(nebula_romname $NEBULA_ROM);
  romname=$(nebula_romname "$rom");
  if [ ! "$rom" ]; then
    ui_print " " "Note: could not tell which ROM is installed; this zip is for $name." " ";
  elif [ "$rom" != "$NEBULA_ROM" ]; then
    ui_print " " "Warning: this zip is for $name, but the installed ROM looks like $romname." \
      "Kernels are built per ROM tree: use the $romname zip if this one does not boot." " ";
  else
    ui_print "ROM: $name";
  fi;
}

# Keep the boot image we are replacing, so a bad kernel can be undone from
# recovery: the last 2 on internal storage, and the newest one gzipped in
# /cache. /cache is plain ext4 that every recovery mounts, while /data needs a
# decrypting recovery (the stock LineageOS recovery cannot read it, and an adb
# sideload from it has no /data at all).
NEBULA_BACKUP=;
NEBULA_CACHE_BACKUP=;
nebula_backup() {
  local dir d f stamp;
  stamp=$(date +%Y%m%d-%H%M%S);
  for d in /data/media/0 /sdcard; do
    if [ ! -d "$d" ] || ! touch "$d/.nebula_w" 2>/dev/null; then continue; fi;
    rm -f "$d/.nebula_w";
    dir="$d/Nebula";
    mkdir -p "$dir" || continue;
    f="$dir/boot-backup-$stamp.img";
    # .tmp then mv: a half-written copy never looks like a backup
    if cp -f "$BOOTIMG" "$f.tmp" && mv -f "$f.tmp" "$f"; then
      ls -t "$dir"/boot-backup-*.img 2>/dev/null | tail -n +3 | while read -r old; do rm -f "$old"; done;
      NEBULA_BACKUP="$f";
      ui_print "Backup of the current boot: $f";
      break;
    fi;
    rm -f "$f.tmp";
  done;
  # the partition dump is mostly zero padding: gzip -1 makes it a fraction of
  # the 128 MiB, so one copy fits next to the recovery logs
  # (only a mounted /cache: an unmounted one is the recovery's RAM disk)
  dir=/cache/Nebula;
  if grep -q ' /cache ' /proc/mounts && mkdir -p "$dir" 2>/dev/null && touch "$dir/.nebula_w" 2>/dev/null; then
    rm -f "$dir/.nebula_w";
    f="$dir/boot-backup-$stamp.img.gz";
    if gzip -1 -c "$BOOTIMG" > "$f.tmp" 2>/dev/null && mv -f "$f.tmp" "$f"; then
      ls -t "$dir"/boot-backup-*.img.gz 2>/dev/null | tail -n +2 | while read -r old; do rm -f "$old"; done;
      NEBULA_CACHE_BACKUP="$f";
      ui_print "Backup of the current boot: $f";
    else
      rm -f "$f.tmp";
    fi;
  fi;
  if [ ! "$NEBULA_BACKUP" -a ! "$NEBULA_CACHE_BACKUP" ]; then
    ui_print " " "Warning: neither internal storage nor /cache is writable (or full), no boot backup kept." " ";
  elif [ "$NEBULA_CACHE_BACKUP" ]; then
    ui_print "Undo from any recovery shell: gunzip -c $NEBULA_CACHE_BACKUP > $BLOCK";
  fi;
}

# nebula_same IMAGE: does the start of the partition equal IMAGE?
nebula_same() {
  dd if="$BLOCK" bs=1048576 2>/dev/null | head -c "$(wc -c < "$1")" | cmp -s - "$1";
}

# Read the partition back; on a mismatch put the old boot back once.
nebula_verify() {
  if nebula_same "$AKHOME/boot-new.img"; then
    ui_print "Boot partition verified.";
    return 0;
  fi;
  ui_print " " "Boot readback differs from the new image, restoring the previous boot...";
  dd if="$BOOTIMG" of="$BLOCK" bs=1048576 2>/dev/null;
  if nebula_same "$BOOTIMG"; then
    abort "Previous boot restored, nothing changed. Aborting...";
  fi;
  if [ "$NEBULA_CACHE_BACKUP" ]; then
    abort " " "Restore failed too! Do not reboot. Write the backup from recovery:" \
      "gunzip -c $NEBULA_CACHE_BACKUP > $BLOCK" "Aborting...";
  fi;
  abort " " "Restore failed too! Do not reboot. Write the backup from recovery:" \
    "dd if=${NEBULA_BACKUP:-<no backup>} of=$BLOCK" "Aborting...";
}

# boot install: split only (no ramdisk unpack/repack), then flash
nebula_romcheck;
split_boot;
nebula_backup;
flash_boot;
nebula_verify;
