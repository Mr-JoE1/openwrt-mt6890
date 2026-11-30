# Applied (sed -i -f) to the STAGED /etc/config/sqm by the install recipe.
# In the FIRST `config queue` section only: drop any `option qdisc|script`
# and add `option qdisc 'fq_codel'` + `option script 'simple.qos'`.
# Hold space = state: empty (before) / in (first queue section) / out (after).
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
a\
	option qdisc 'fq_codel'\
	option script 'simple.qos'
}
b
}
x
/^in$/{
x
/^[[:space:]]*option[[:space:]][[:space:]]*\(qdisc\|script\)[[:space:]]/d
b
}
x
