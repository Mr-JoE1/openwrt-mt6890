'use strict';
'require view';
'require poll';
'require rpc';

/* rpcd plugin /usr/libexec/rpcd/luci.mt6890, ACL luci-app-mt6890 */
var callStatus = rpc.declare({
	object: 'luci.mt6890',
	method: 'status'
});

function val(v) {
	return (v == null || v === '') ? _('n/a') : String(v);
}

function num(v, unit) {
	return (v == null) ? _('n/a') : String(v) + (unit ? ' ' + unit : '');
}

function table(rows) {
	return E('table', { 'class': 'table' }, rows.map(function(r) {
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', 'width': '33%' }, [ r[0] ]),
			E('td', { 'class': 'td left' }, [ r[1] ])
		]);
	}));
}

function fill(box, d) {
	var s = d.signal || {};
	var up = (d.wan_up === true) ? _('Yes') : (d.wan_up === false) ? _('No') : _('n/a');

	while (box.firstChild)
		box.removeChild(box.firstChild);

	box.appendChild(E('h3', _('Modem')));
	box.appendChild(table([
		[ _('Hostname'), val(d.hostname) ],
		[ _('Port version'), val(d.port_version) ],
		[ _('OpenWrt release'), val(d.openwrt_release) ],
		[ _('Boot slot'), val(d.boot_slot) ],
		[ _('SIM'), val(d.sim) ],
		[ _('Registration'), val(d.registration) ],
		[ _('Operator (PLMN)'), val(d.operator_plmn) ],
		[ _('Access technology'), val(d.act) ],
		[ _('RAT mode'), val(d.rat_mode) ],
		[ _('Radio'), val(d.radio) ],
		[ _('IMEI'), val(d.imei) ],
		[ _('RSRP'), num(s.rsrp, 'dBm') ],
		[ _('RSRQ'), num(s.rsrq, 'dB') ],
		[ _('SNR'), num(s.snr, 'dB') ],
		[ _('CQI'), num(s.cqi) ]
	]));

	box.appendChild(E('h3', _('Bearer')));
	box.appendChild(table([
		[ _('WAN up'), up ],
		[ _('IPv4 address'), val(d.wan_ipv4) ],
		[ _('Bearer interface'), val(d.bearer_iface) ],
		[ _('APN'), val(d.apn) ],
		[ _('Gateway'), val(d.gateway) ],
		[ _('DNS'), val(d.dns) ]
	]));
}

return view.extend({
	load: function() {
		return L.resolveDefault(callStatus(), {});
	},

	render: function(data) {
		var box = E('div', { 'class': 'cbi-section' });

		fill(box, data || {});

		poll.add(function() {
			return L.resolveDefault(callStatus(), {}).then(function(d) {
				fill(box, d || {});
			});
		}, 10);

		return E([
			E('h2', _('Cellular')),
			box
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
