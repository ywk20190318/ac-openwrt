module("luci.controller.concord", package.seeall)

local fs = require "nixio.fs"

function index()
	if not fs.access("/etc/config/concord") then
		return
	end

	entry({"admin", "services", "concord"},
		cbi("concord"),
		_("Concord"),
		60).dependent = true
end
