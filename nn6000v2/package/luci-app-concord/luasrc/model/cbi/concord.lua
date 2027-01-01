local sys = require "luci.sys"

local m = Map("concord", translate("Concord"),
	translate("Clash-compatible proxy core for NN6000 V2. The factory profile does not take over DNS or device traffic."))

local s = m:section(NamedSection, "main", "concord", translate("Service"))
s.addremove = false

local enabled = s:option(Flag, "enabled", translate("Enable Concord"))
enabled.rmempty = false
enabled.default = "0"
enabled.description = translate("Disabled by default. Enabling the service starts the core, but the factory profile still has no proxy listener, DNS interception, TUN or HTTPS MITM.")

local status = s:option(DummyValue, "_status", translate("Process status"))
status.rawhtml = false
status.cfgvalue = function()
	if sys.call("pgrep -x concord >/dev/null 2>&1") == 0 then
		return translate("Running")
	end
	return translate("Stopped")
end

function m.on_after_commit(self)
	sys.call("/etc/init.d/concord restart >/dev/null 2>&1")
end

return m
