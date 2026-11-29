'use strict';
'require form';
'require network';

network.registerPatternVirtual(/^ccmni.+$/);
network.registerErrorCode('NO_IMEI',                    _('No IMEI, data call not started'));
network.registerErrorCode('SIM_NOT_INITIALIZED',        _('SIM is not ready'));
network.registerErrorCode('SIM_PIN_LOCKED',             _('SIM is PIN locked'));
network.registerErrorCode('SIM_PUK_LOCKED',             _('SIM is PUK locked'));
network.registerErrorCode('CFUN_IS_OFF',                _('Modem radio is off'));
network.registerErrorCode('MODEM_EXCEPTION',            _('Modem is in exception state'));
network.registerErrorCode('INVALID_SIM',                _('Invalid SIM slot'));
network.registerErrorCode('INVALID_REPLY',              _('Invalid reply from the modem'));
network.registerErrorCode('CONNECT_FAILED_RETRY_LATER', _('Unable to connect, retrying'));
network.registerErrorCode('BRIDGE_MODE_UNSUPPORTED',    _('Bridge mode is not supported'));

return network.registerProtocol('mtkmipc', {
	getI18n: function() {
		return _('MediaTek MIPC cellular');
	},

	getIfname: function() {
		return this._ubus('l3_device') || 'ccmni%s'.format(this.sid);
	},

	getPackageName: function() {
		return 'mt6890-mtkmipc';
	},

	isFloating: function() {
		return true;
	},

	isVirtual: function() {
		return true;
	},

	getDevices: function() {
		return null;
	},

	containsDevice: function(ifname) {
		return (network.getIfnameOf(ifname) == this.getIfname());
	},

	renderFormOptions: function(s) {
		var o;

		/* auto_conf: APN/IP type/auth are filled from the SIM database */
		o = s.taboption('general', form.Flag, 'auto_conf', _('Automatic configuration'),
			_('Take the APN and PLMN from the SIM'));
		o.default = o.enabled;
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'apn', _('APN'));
		o.placeholder = 'internet';
		o.depends('auto_conf', '0');
		o.validate = function(section_id, value) {
			if (value == null || value == '')
				return true;

			if (!/^[a-zA-Z0-9\-.]*[a-zA-Z0-9]$/.test(value))
				return _('Invalid APN provided');

			return true;
		};

		o = s.taboption('general', form.Value, 'plmn', _('PLMN'),
			_('Optional MCC+MNC (5 or 6 digits)'));
		o.optional = true;
		o.depends('auto_conf', '0');
		o.datatype = 'and(uinteger,minlength(5),maxlength(6))';

		o = s.taboption('general', form.ListValue, 'iptype', _('IP type'));
		o.value('3', _('IPv4/IPv6'));
		o.value('1', _('IPv4'));
		o.value('2', _('IPv6'));
		o.default = '3';
		o.depends('auto_conf', '0');

		o = s.taboption('general', form.ListValue, 'roamingtype', _('Roaming IP type'));
		o.value('3', _('IPv4/IPv6'));
		o.value('1', _('IPv4'));
		o.value('2', _('IPv6'));
		o.default = '3';
		o.depends('auto_conf', '0');

		o = s.taboption('general', form.ListValue, 'auth', _('Authentication type'));
		o.value('0', _('None'));
		o.value('1', 'PAP');
		o.value('2', 'CHAP');
		o.value('3', 'PAP/CHAP');
		o.default = '0';
		o.depends('auto_conf', '0');

		o = s.taboption('general', form.Value, 'username', _('PAP/CHAP username'));
		o.depends({ auto_conf: '0', auth: '1' });
		o.depends({ auto_conf: '0', auth: '2' });
		o.depends({ auto_conf: '0', auth: '3' });

		o = s.taboption('general', form.Value, 'password', _('PAP/CHAP password'));
		o.depends({ auto_conf: '0', auth: '1' });
		o.depends({ auto_conf: '0', auth: '2' });
		o.depends({ auto_conf: '0', auth: '3' });
		o.password = true;

		o = s.taboption('general', form.ListValue, 'rat_mode', _('Radio access technology'));
		o.value('', _('Keep modem setting'));
		o.value('21', _('3G/4G/5G'));
		o.value('19', _('4G/5G'));
		o.value('15', _('5G only'));
		o.value('3', _('4G only'));
		o.default = '21';

		o = s.taboption('advanced', form.Value, 'metric', _('Use gateway metric'));
		o.placeholder = '0';
		o.datatype = 'uinteger';
	}
});
