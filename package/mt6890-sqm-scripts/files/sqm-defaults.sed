# Applied (sed -i -f) to the STAGED /etc/config/sqm after simple-qos.sed.
# - line 1: header comment (once)
# - FIRST `config queue` section only: rename it to 'wan', download 150000,
#   upload 40000 (measured cellular link). `enabled` and `interface` are kept.
# Hold space = state: empty (before) / in (first queue section) / out (after).
1{
/^# DWR-2000M/!i\
# DWR-2000M: interface is set to the cellular WAN device (ccmniN) by /etc/hotplug.d/iface/20-sqm-wan-iface on every wan ifup
}
/^config /{
x
/^out$/{
x
b
}
/^in$/{
s/.*/out/
x
b
}
x
/^config queue/{
x
s/.*/in/
x
s/^config queue.*/config queue 'wan'/
}
b
}
x
/^in$/{
x
s/^\([[:space:]]*option[[:space:]][[:space:]]*download[[:space:]][[:space:]]*\).*/\1'150000'/
s/^\([[:space:]]*option[[:space:]][[:space:]]*upload[[:space:]][[:space:]]*\).*/\1'40000'/
b
}
x
