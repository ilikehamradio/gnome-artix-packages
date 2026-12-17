# Session D-Bus for a graphical login, run inside the elogind login session so
# polkit sees the apps it starts as active and local (see artix-toolbox.sh)
if [ -z "$GDMSESSION" ] && [ -z "$DBUS_SESSION_BUS_ADDRESS" ] && [ -n "$XDG_RUNTIME_DIR" ] && [ -n "$XDG_SESSION_ID" ]; then
  case $XDG_SESSION_TYPE in wayland|x11)
    _bus=$XDG_RUNTIME_DIR/bus
    # PID of the bus already on that socket, if any
    _pid=$(dbus-send --bus="unix:path=$_bus" --dest=org.freedesktop.DBus --print-reply=literal \
      /org/freedesktop/DBus org.freedesktop.DBus.GetConnectionUnixProcessID string:org.freedesktop.DBus 2>/dev/null)
    _pid=${_pid##* }
    if [ -n "$_pid" ]; then
      # Keep it only if it lives in a session that is still logged in
      _cg=$(sed -n 's|^0::/||p' /proc/"$_pid"/cgroup 2>/dev/null)
      case $_cg in
        '' | *[!0-9]*) _state= ;;
        *) _state=$(loginctl show-session "$_cg" -p State --value 2>/dev/null) ;;
      esac
      case $_state in active | online) ;; *)
        kill "$_pid" 2>/dev/null
        _i=0
        while kill -0 "$_pid" 2>/dev/null && [ $_i -lt 30 ]; do sleep 0.1; _i=$((_i + 1)); done
        _pid= ;;
      esac
    fi
    if [ -z "$_pid" ]; then
      rm -f "$_bus"
      dbus-daemon --session --fork --address="unix:path=$_bus" >/dev/null 2>&1
      _i=0
      while [ ! -S "$_bus" ] && [ $_i -lt 50 ]; do sleep 0.1; _i=$((_i + 1)); done
    fi
    [ -S "$_bus" ] && export DBUS_SESSION_BUS_ADDRESS="unix:path=$_bus"
    unset _bus _pid _cg _state _i
    ;;
  esac
fi
