"""
Module: keyway.tools.headless_locale_service
Purpose: Stand in for systemd-localed on a private bus, for the headless login screen test.
Created: 2026-11-29
Architecture: A login screen takes its keyboard layouts from the system, not from a user's
settings. This answers with the layouts the test wants, so that the test neither depends on
the machine's own nor reaches its real system bus. Prints READY once it can be asked.
"""

import sys

from gi.repository import Gio, GLib

BUS_NAME = "org.freedesktop.locale1"
OBJECT_PATH = "/org/freedesktop/locale1"
INTERFACE_XML = f"""<node><interface name="{BUS_NAME}">
<property name="X11Layout" type="s" access="read"/>
<property name="X11Variant" type="s" access="read"/>
<property name="X11Options" type="s" access="read"/>
<property name="X11Model" type="s" access="read"/>
</interface></node>"""
KEYBOARD_MODEL = "pc105"


def main():
    address, layouts, variants = sys.argv[1:]
    values = {"X11Layout": layouts, "X11Variant": variants, "X11Options": "",
              "X11Model": KEYBOARD_MODEL}
    flags = (Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT
             | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION)
    connection = Gio.DBusConnection.new_for_address_sync(address, flags, None, None)
    interface = Gio.DBusNodeInfo.new_for_xml(INTERFACE_XML).interfaces[0]

    def read_property(_connection, _sender, _path, _interface, name):
        return GLib.Variant("s", values[name])

    # The older name of the same call, for a GLib that does not have the newer one yet.
    register = getattr(connection, "register_object_with_closures2", connection.register_object)
    register(OBJECT_PATH, interface, None, read_property, None)
    Gio.bus_own_name_on_connection(connection, BUS_NAME, Gio.BusNameOwnerFlags.NONE, None, None)
    print("READY", flush=True)
    GLib.MainLoop().run()


if __name__ == "__main__":
    main()
