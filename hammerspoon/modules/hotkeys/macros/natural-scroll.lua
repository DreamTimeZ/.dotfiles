local M = {}

-- Private framework, but the one the Trackpad settings pane itself calls. Its setter saves the preference
-- and also tells WindowServer, which `defaults write` does not. Don't click through System Settings
-- instead: element paths there failed on macOS 27.3.1.
-- The setter compares all 64 bits of its argument, so bind it as long, not bool.
local TOGGLE_SCRIPT = [=[
ObjC.import("Foundation");
$.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/PreferencePanesSupport.framework").load;
ObjC.bindFunction("swipeScrollDirection", ["bool", []]);
ObjC.bindFunction("setSwipeScrollDirection", ["void", ["long"]]);

const natural = !$.swipeScrollDirection();
$.setSwipeScrollDirection(natural ? 1 : 0);
if ($.swipeScrollDirection() !== natural) throw new Error("setting did not change");
]=]

function M.toggle()
    local task = hs.task.new("/usr/bin/osascript", function(code, stdout, stderr)
        if code ~= 0 then
            local msg = stderr ~= "" and stderr:gsub("%s+$", "") or "unknown error"
            hs.alert.show("Natural Scroll: failed (" .. msg .. ")")
        end
    end, { "-l", "JavaScript", "-e", TOGGLE_SCRIPT })
    task:start()
end

return M
