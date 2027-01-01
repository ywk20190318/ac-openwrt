module("luci.controller.concord", package.seeall)

function index()
	if not nixio.fs.access("/etc/config/concord") then
		return
	end

	entry({"admin", "services", "concord"},
		cbi("concord"),
		_("Concord"),
		60).dependent = true
end
