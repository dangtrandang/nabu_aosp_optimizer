#!/system/bin/sh
MODDIR="${0%/*}"

DEVICE_MODEL=$(getprop ro.product.model)
DEVICE_CODENAME=$(getprop ro.product.device)
[ -z "$DEVICE_MODEL" ] && DEVICE_MODEL="Xiaomi Pad 5"
[ -z "$DEVICE_CODENAME" ] && DEVICE_CODENAME="nabu"

echo "======================================"
echo "  NABU AOSP 16 OPTIMIZER v1.5.1"
echo "  Device: $DEVICE_MODEL ($DEVICE_CODENAME)"
echo "======================================"
echo ""
sh "$MODDIR/optimizer.sh" manual
echo ""
echo "======================================"
echo " [OK] TOI UU HOAN TAT!"
echo " Giu man hinh 8 giay de xem ket qua..."
echo "======================================"
sleep 8
