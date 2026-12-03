-- Behaviour tests for the gl-repeater patches, run with stock Lua 5.4.
-- Each patched function is loaded on its own (see extract_proto.py) and run
-- against mocks, once from the original GL bytecode and once patched.
--
-- usage: lua test_patches.lua DIR
--   DIR holds {orig,patched,keepap,gwcount}-{check_status,listen_event,
--   disconnect,inactivity_check}.luac ("keepap" adds fix 5 to "patched",
--   "gwcount" adds fix 6 to "keepap")

local dir = assert(arg[1], "usage: lua test_patches.lua DIR")
local failures = 0

local function check(cond, msg)
    if cond then
        print("ok    " .. msg)
    else
        print("FAIL  " .. msg)
        failures = failures + 1
    end
end

local function load_fn(kind, name)
    return assert(loadfile(dir .. "/" .. kind .. "-" .. name .. ".luac", "b"))
end

-- set upvalues by name; every given name must exist
local function bind(f, values)
    local seen, i = {}, 1
    while true do
        local name = debug.getupvalue(f, i)
        if not name then break end
        if values[name] ~= nil then
            debug.setupvalue(f, i, values[name])
            seen[name] = true
        end
        i = i + 1
    end
    for k in pairs(values) do
        assert(seen[k], "function has no upvalue " .. k)
    end
end

local function recorder()
    local ev = {}
    local function rec(...)
        local t = table.pack(...)
        for i = 1, t.n do t[i] = tostring(t[i]) end
        ev[#ev + 1] = table.concat(t, " ", 1, t.n)
    end
    return ev, rec
end

local function index_of(ev, pattern, from)
    for i = from or 1, #ev do
        if ev[i]:find(pattern) then return i end
    end
end

local function count(ev, pattern)
    local n = 0
    for _, e in ipairs(ev) do
        if e:find(pattern) then n = n + 1 end
    end
    return n
end

---------------------------------------------------------------- check_status

local STATES = { DISCONNECTED = 1, CONNECTING = 2, CONNECTED = 3 }

-- script(step, env) is called on each cond_status:wait(); returning false ends
-- the wait loop the way a failed wait does
local function run_check_status(kind, script)
    local f = load_fn(kind, "check_status")
    local ev, rec = recorder()
    local timers = {}
    local self, ctx, step = nil, { bss = { bssid = "aa:aa:aa:aa:aa:aa" } }, 0
    local time = {
        at = function(delay, fn)
            local t = { delay = delay, fn = fn, cancelled = false }
            function t:cancel()
                self.cancelled = true
                rec("cancel", self.delay)
            end
            timers[#timers + 1] = t
            rec("timer", delay)
            return t
        end,
        now = function() return 1000 end,
    }
    local function fire(t)
        if not t.cancelled then
            rec("fire", t.delay)
            t.fn()
        end
    end
    self = {
        state = STATES.CONNECTING,
        net = { ssid = "Lounge", network = "wwan", dev = { iface = "wlan4" } },
        cfg = { ip_wait_time = "15", switch_interval = 30 },
        signal_monitor_tmr = { set = function() end },
        cond_status = {
            wait = function()
                step = step + 1
                rec("wake", step)
                return script(step, { self = self, ctx = ctx, timers = timers, fire = fire })
            end,
        },
        update_selected = function() end,
        notify_status = function() end,
        schedule_no_ip_recover_check = function() rec("no_ip_check") end,
        on_interface_up = function() end,
        on_disconnect = function(s, _, _, _)
            rec("on_disconnect", s.fail_type)
            s.state = STATES.DISCONNECTED
        end,
        disconnect = function() rec("disconnect") end,
        switch = function() rec("switch") end,
        connect_bss = function() rec("connect_bss") end,
    }
    bind(f, {
        vendor = { get_timeout_period = function() return 35 end },
        time = time,
        log = {
            info = function(...) rec("info", ...) end,
            err = function(...) rec("err", ...) end,
            debug = function() end,
        },
        states = STATES,
        sys = { uptime = function() return 500 end },
        select_next_bss = function() return nil end,
        link = { set = function() end },
        start_assoc_inactivity_check_tmr = function() rec("start_inactivity") end,
        _ENV = _G,
        ubus = { call = function() return { up = false } end },
        stop_assoc_inactivity_check_tmr = function() rec("stop_inactivity") end,
    })
    f(self, ctx)
    return ev, timers
end

-- 1. a wake-up with no event (the 11:40:47 stale signal), then time passes
local function empty_wake(step, e)
    if step == 1 then return true end
    if step == 2 then
        e.fire(e.timers[1])
        return true
    end
    return false
end

do
    local ev = run_check_status("orig", empty_wake)
    check(index_of(ev, "^cancel 35") < index_of(ev, "^wake 2"),
        "orig check_status: empty wake-up cancels the 35 s connect timeout (bug reproduced)")
    check(not index_of(ev, "connect timeout"),
        "orig check_status: attempt never times out after an empty wake-up (bug reproduced)")

    ev = run_check_status("patched", empty_wake)
    check(index_of(ev, "^fire 35") and index_of(ev, "^err connect timeout"),
        "patched check_status: connect timeout still fires after an empty wake-up")
    check(index_of(ev, "^on_disconnect timeout"),
        "patched check_status: timeout path calls on_disconnect with fail_type timeout")
    check(not index_of(ev, "^cancel 35", 1) or index_of(ev, "^cancel 35") > index_of(ev, "^fire 35"),
        "patched check_status: no cancel of the connect timeout before it fires")
    check(index_of(ev, "check status exited"), "patched check_status: loop exits")
end

-- 2. connected: the timeout must be cancelled, as before
local function connected(step, e)
    if step == 1 then
        e.ctx.connected = true
        return true
    end
    return false
end

for _, kind in ipairs({ "orig", "patched" }) do
    local ev, timers = run_check_status(kind, connected)
    local c, conn = index_of(ev, "^cancel 35"), index_of(ev, "^info connected to Lounge")
    check(c and conn and c < conn, kind .. " check_status: connected cancels the timeout before handling")
    check(timers[1].cancelled and count(ev, "connect timeout") == 0, kind .. " check_status: no timeout after connect")
    check(index_of(ev, "^no_ip_check"), kind .. " check_status: connected branch runs to the no-ip check")
end

-- 3. disconnected: the timeout is cancelled and the 5 s confirm takes over
local function disconnected(step, e)
    if step == 1 then
        e.ctx.disconnected = true
        return true
    end
    if step == 2 then
        e.fire(e.timers[2])
        return true
    end
    return false
end

for _, kind in ipairs({ "orig", "patched" }) do
    local ev = run_check_status(kind, disconnected)
    local c, d = index_of(ev, "^cancel 35"), index_of(ev, "^err disconnected from Lounge")
    check(c and d and c < d, kind .. " check_status: disconnected cancels the connect timeout")
    check(index_of(ev, "^timer 5") and index_of(ev, "confirmed"), kind .. " check_status: 5 s confirm fires")
    check(count(ev, "connect timeout") == 0, kind .. " check_status: no connect timeout on the disconnect path")
end

---------------------------------------------------------------- listen_event

local function run_listen(kind, lines)
    local f = load_fn(kind, "listen_event")
    local got = {}
    local ctx = { dev = { iface = "wlan4", type = "qcacld32" }, bss = { bssid = "aa:aa:aa:aa:aa:aa" } }
    local i = 0
    local sock = {
        recv = function()
            i = i + 1
            if lines[i] == nil then
                ctx.exit = true
                return ""
            end
            return lines[i]
        end,
        send = function() end,
        close = function() end,
    }
    bind(f, {
        is_ath9k_driver = function() return false end,
        wpa_get_status = function() return nil end,
        time = { sleep = function() end, at = function() return { cancel = function() end } end },
        log = { info = function() end, err = function() end, debug = function() end },
        wpactl_connect = function() return sock end,
        is_sft_model = function() return false end,
        is_mt798x_driver = function() return false end,
        fixed_eap_network_issue = function() end,
        _ENV = setmetatable({ eco = { run = function(fn) fn() end } }, { __index = _G }),
        notify_event = function(_, c, e)
            for _, k in ipairs({ "key", "disconnected", "connected" }) do c[k] = e[k] end
            for k in pairs(e) do got[#got + 1] = k end
        end,
    })
    assert(f(ctx, {}) == true, "listen_event did not start")
    return table.concat(got, ",")
end

local roam_lines = {
    "<3>CTRL-EVENT-DISCONNECTED bssid=bb:bb:bb:bb:bb:bb reason=3",            -- foreign, before connect
    "<3>CTRL-EVENT-CONNECTED - Connection to bb:bb:bb:bb:bb:bb completed [id=0 id_str=]",
    "<3>CTRL-EVENT-DISCONNECTED bssid=bb:bb:bb:bb:bb:bb reason=4 locally_generated=1",
    "<3>CTRL-EVENT-DISCONNECTED bssid=aa:aa:aa:aa:aa:aa reason=3",            -- the BSS it was asked to join
}

check(run_listen("orig", roam_lines) == "connected,disconnected",
    "orig listen_event: drops a disconnect from the AP it actually joined (bug reproduced)")
check(run_listen("patched", roam_lines) == "connected,disconnected,disconnected",
    "patched listen_event: reports that disconnect once connected")
check(run_listen("patched", { roam_lines[1] }) == "",
    "patched listen_event: still drops a foreign disconnect before any connect")

---------------------------------------------------------------- disconnect

-- net: the network object handed to disconnect(); default as before.
-- Returns the shell commands run and the info log lines.
local function run_disconnect(kind, net)
    local f = load_fn(kind, "disconnect")
    local cmds, logs = {}, {}
    local sections = {
        { [".name"] = "wifi2g", network = "lan", device = "wifi0", ifname = "wlan0" },
        { [".name"] = "guest2g", network = "guest", device = "wifi0" },
    }
    local cursor = {
        get = function(_, cfg) if cfg == "glconfig" then return "router" end end,
        delete = function() end,
        set = function() end,
        commit = function() end,
        close = function() end,
        each = function()
            local i = 0
            return function()
                i = i + 1
                return sections[i]
            end
        end,
    }
    bind(f, {
        is_dbdc_repeater_model = function() return false end,
        time = { sleep = function() end, at = function() end },
        uci = { cursor = function() return cursor end },
        file = { access = function(p) return p == "/lib/wifi/qcacld32.sh" end },
        log = {
            info = function(...) logs[#logs + 1] = table.concat({ ... }, " ") end,
            err = function() end,
            debug = function() end,
        },
        _ENV = _G,
        sys = {
            sh = function(cmd)
                cmds[#cmds + 1] = type(cmd) == "table" and table.concat(cmd, " ") or cmd
                return "", ""
            end,
        },
    })
    if net == nil then
        net = { dev = { iface = "wlan3", sid = "wifi0" } }
    elseif net == false then
        net = nil
    end
    f(net)
    return cmds, logs
end

local function sh_quote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- run a recorded shell command with the two absolute paths swapped for stubs
-- that log their arguments, and return the log
local function run_stubbed(cmd)
    local tmp = assert(io.popen("mktemp -d")):read("l")
    local logf = tmp .. "/calls"
    for _, stub in ipairs({ "init", "wifi" }) do
        local fh = assert(io.open(tmp .. "/" .. stub, "w"))
        fh:write("#!/bin/sh\necho \"" .. stub .. " $*\" >> " .. sh_quote(logf) .. "\n")
        fh:close()
        assert(os.execute("chmod +x " .. sh_quote(tmp .. "/" .. stub)))
    end
    local c = cmd:gsub("/etc/init%.d/wpa%-supplicant_qcacld%.init", tmp .. "/init")
                 :gsub("/sbin/wifi", tmp .. "/wifi")
    assert(os.execute(c), "stubbed command failed: " .. c)
    local out = assert(io.open(logf)):read("a")
    assert(os.execute("rm -rf " .. sh_quote(tmp)))
    return out
end

do
    local orig, patched = run_disconnect("orig"), run_disconnect("patched")
    check(orig[1] == "/sbin/wifi multi_down wifi0 wlan3", "orig disconnect: first command is the STA multi_down")
    check(#orig == #patched, "disconnect: same number of commands orig and patched")
    for i = 2, #orig do
        check(orig[i] == patched[i], "disconnect: command " .. i .. " unchanged: " .. orig[i])
    end
    check(run_stubbed(orig[1]) == "wifi multi_down wifi0 wlan3\n",
        "orig disconnect: never stops the STA supplicant itself")
    check(run_stubbed(patched[1]) == "init stop wlan3\nwifi multi_down wifi0 wlan3\n",
        "patched disconnect: stops the wlan3 supplicant, then runs the same multi_down")
end

---------------------------------------------------------------- fix 5: keep the AP

do
    local function marked()
        return { dev = { iface = "wlan3", sid = "wifi0" }, mudi_keep_ap = true }
    end
    local patched = run_disconnect("patched")
    local plain = run_disconnect("keepap")
    check(#plain == #patched, "keepap disconnect, unmarked: same number of commands as patched")
    for i = 1, #patched do
        check(plain[i] == patched[i], "keepap disconnect, unmarked: command " .. i .. " unchanged")
    end
    local cmds, logs = run_disconnect("keepap", marked())
    check(#cmds == 1 and cmds[1] == patched[1],
        "keepap disconnect, marked: only the STA supplicant stop and multi_down run")
    check(count(cmds, "hostapd_cli") + count(cmds, "multi_up") + count(cmds, "wlan0") == 0,
        "keepap disconnect, marked: no AP disassociate, multi_down or multi_up")
    check(index_of(logs, "keep the AP up") ~= nil,
        "keepap disconnect, marked: logs that it keeps the AP up")
    check(#run_disconnect("patched", marked()) == #patched,
        "patched disconnect: the mark alone changes nothing (AP still restarted)")
    check(#run_disconnect("keepap", false) == #run_disconnect("patched", false),
        "keepap disconnect: nil network object behaves as before")
end

-- o: gw (default "192.168.0.1"; false for none), fail_cnt (14), pmf (true),
-- interval (1). Returns the events, the network object and self.
local function run_inactivity(kind, reachable, o)
    o = o or {}
    local f = load_fn(kind, "inactivity_check")
    local ev, rec = recorder()
    local tm = { set = function(_, t) rec("set", t) end }
    local net = { ssid = "Lounge", dev = { iface = "wlan4" } }
    local gw = o.gw == nil and "192.168.0.1" or o.gw or nil
    local self = {
        check_assoc_inactivity_tmr = tm,
        state = STATES.CONNECTED,
        net = net,
        inactivity_check_bound_net = net,
        inactivity_check_bound_iface = "wlan4",
        inactivity_check_fail_cnt = o.fail_cnt or 14,
        inactivity_check_pmf_mode = o.pmf == nil and true or o.pmf,
        inactivity_check_interval = o.interval or 1,
        cfg = { inactive_check_cnt = 15, switch_interval = 30 },
        cond_status = { signal = function() rec("signal") end },
    }
    function self:get_network() return "wwan" end
    function self:disconnect() rec("disconnect", "mark=" .. tostring(self.net.mudi_keep_ap)) end
    function self:notify_status() rec("notify_status") end
    function self:switch(t) rec("switch", t) end
    bind(f, {
        states = STATES,
        stop_assoc_inactivity_check_tmr = function() rec("stop") end,
        get_wwan_gateway = function() return gw end,
        ASSOC_INACTIVITY_INTERVAL = 10,
        get_assoc_inactivity_check_iface = function() return "wlan4" end,
        check_gw_arping_status = function() return reachable end,
        log = {
            info = function(...) rec("info", ...) end,
            err = function(...) rec("err", ...) end,
        },
    })
    f(self, tm, { bss = { bssid = "aa:aa:aa:aa:aa:aa" } })
    return ev, net, self
end

do
    local o_ev = run_inactivity("orig", false)
    local k_ev, k_net = run_inactivity("keepap", false)
    check(index_of(o_ev, "^disconnect mark=nil") ~= nil,
        "orig inactivity check: 15th failure reconnects without marking the network")
    check(index_of(k_ev, "^disconnect mark=true") ~= nil,
        "keepap inactivity check: network marked during self:disconnect()")
    check(k_net.mudi_keep_ap == nil, "keepap inactivity check: mark cleared after the call")
    check(#o_ev == #k_ev, "keepap inactivity check: same number of steps as orig")
    for i = 1, #o_ev do
        if not o_ev[i]:find("^disconnect") then
            check(o_ev[i] == k_ev[i], "keepap inactivity check: step " .. i .. " unchanged: " .. o_ev[i])
        end
    end
    check(index_of(k_ev, "^switch 0") ~= nil,
        "keepap inactivity check: still switches straight back to the same network")
    local o2, k2 = run_inactivity("orig", true), run_inactivity("keepap", true)
    check(table.concat(o2, "|") == table.concat(k2, "|") and index_of(k2, "^disconnect") == nil,
        "keepap inactivity check: reachable-gateway path unchanged and never disconnects")
end

---------------------------------------------------------------- fix 6: count "no gateway"

do
    local none = { gw = false, fail_cnt = 3 }
    -- before fix 6: no gateway re-arms the timer and counts nothing
    for _, kind in ipairs({ "orig", "keepap" }) do
        local ev, _, s = run_inactivity(kind, false, none)
        check(table.concat(ev, "|") == "set 10" and s.inactivity_check_fail_cnt == 3,
            kind .. " inactivity check, no gateway: only re-arms (10 s), never counts")
    end
    local ev, _, s = run_inactivity("gwcount", false, none)
    check(s.inactivity_check_fail_cnt == 4, "gwcount inactivity check, no gateway: counts one failure")
    check(ev[1] == "err The connection inactivity check: no wwan gateway 4 / 15 iface wlan4",
        "gwcount inactivity check, no gateway: logs count, limit and interface: " .. tostring(ev[1]))
    check(#ev == 2 and ev[2] == "set 1",
        "gwcount inactivity check, no gateway, below the limit: re-arms at the check interval (1 s)")
    check(index_of(ev, "^disconnect") == nil, "gwcount inactivity check, no gateway: no reconnect below the limit")

    local ev2, n2, s2 = run_inactivity("gwcount", false, { gw = false, fail_cnt = 14 })
    check(s2.inactivity_check_fail_cnt == 15, "gwcount inactivity check, no gateway: reaches the limit")
    check(index_of(ev2, "^err The connection is inactivity, reconnect to  Lounge") ~= nil,
        "gwcount inactivity check, no gateway at the limit: logs the reconnect")
    check(index_of(ev2, "^disconnect mark=true") ~= nil and n2.mudi_keep_ap == nil,
        "gwcount inactivity check, no gateway at the limit: reconnects with fix 5's mark, then clears it")
    check(index_of(ev2, "^switch 0") ~= nil and index_of(ev2, "^notify_status") ~= nil,
        "gwcount inactivity check, no gateway at the limit: switches back to the same network")
    local _, _, k_at = run_inactivity("keepap", false, { gw = false, fail_cnt = 14 })
    check(k_at.inactivity_check_fail_cnt == 14, "keepap inactivity check: no gateway at 14 never reaches the limit")

    local ev3 = run_inactivity("gwcount", false, { gw = false, fail_cnt = 3, pmf = false, interval = 10 })
    check(index_of(ev3, "^info Gateway unreachable, switch check interval to 1s") ~= nil and ev3[#ev3] == "set 1",
        "gwcount inactivity check, no gateway, PMF off: switches to the 1 s interval like a failed probe")

    for _, reachable in ipairs({ true, false }) do
        local k = run_inactivity("keepap", reachable)
        local g = run_inactivity("gwcount", reachable)
        check(table.concat(k, "|") == table.concat(g, "|"),
            "gwcount inactivity check, gateway present (reachable=" .. tostring(reachable) .. "): same steps as keepap")
    end
end

print(failures == 0 and "all tests passed" or (failures .. " test(s) failed"))
os.exit(failures == 0 and 0 or 1)
