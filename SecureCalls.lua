local ADDON_NAME, ns = ...

-- Blizzard frame methods and map navigation APIs write secure state. Calling
-- them from addon execution taints that state for the rest of the session, and
-- the next protected map call is refused. Route those writes through a secure
-- delegate or a secure call when the client provides one.
local function SecureCall(handler, ...)
    if type(handler) ~= "function" then
        return nil
    end
    if type(CreateSecureDelegate) == "function" then
        local ok, delegate = pcall(CreateSecureDelegate, handler)
        if ok and type(delegate) == "function" then
            return delegate(...)
        end
        if type(securecallfunction) == "function" then
            ok, delegate = pcall(securecallfunction, CreateSecureDelegate, handler)
            if ok and type(delegate) == "function" then
                return delegate(...)
            end
        end
    end
    if type(securecallfunction) == "function" then
        return securecallfunction(handler, ...)
    end
    -- Clients without either path keep the operation working, but the write
    -- stays in addon execution. Callers that cannot accept that must check.
    return handler(...)
end

ns.SecureCall = SecureCall

--- Wraps a callback that Blizzard will invoke later, such as a menu builder.
--- The delegate keeps that callback out of the addon's insecure execution when
--- the client supports one.
--- @return function|nil
function ns.SecureDelegate(handler)
    if type(handler) ~= "function" then
        return nil
    end
    if type(CreateSecureDelegate) == "function" then
        local ok, delegate = pcall(CreateSecureDelegate, handler)
        if ok and type(delegate) == "function" then
            return delegate
        end
    end
    if type(securecallfunction) == "function" then
        return function(...)
            return securecallfunction(handler, ...)
        end
    end
    return nil
end

local function HasSecurePath()
    return type(CreateSecureDelegate) == "function"
        or type(securecallfunction) == "function"
end

--- Returns false when the client has no secure path, so callers never record
--- an addon-execution write as a secure success.
--- @return boolean ok
function ns.TrySecureCall(handler, ...)
    if type(handler) ~= "function" or not HasSecurePath() then
        return false
    end
    return pcall(SecureCall, handler, ...)
end
