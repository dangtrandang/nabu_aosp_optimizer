#!/system/bin/sh
ui_print "********************************************"
ui_print " Nabu (Xiaomi Pad 5) AOSP 16 Optimizer v1.5.1 "
ui_print "********************************************"
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/optimizer.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/launcher_watchdog.sh" 0 0 0755
[ -f "$MODPATH/system/bin/nabu-opt" ] && set_perm "$MODPATH/system/bin/nabu-opt" 0 0 0755
ui_print "- Da cai dat thanh cong. Hay khoi dong lai may!"
