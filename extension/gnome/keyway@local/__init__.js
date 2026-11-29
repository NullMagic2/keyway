// Module: keyway.extension.gnome.script_loader
// Purpose: Do in GNOME Shell 42 to 44 what extension.js does in later ones: load Keyway's
// adapter, and load it again when keyway restart asks.
// Created: 2026-11-29
// Architecture: Those Shells read an extension as a script, which extension.js is not. Their
// importer looks in a file of this name for what it is asked for before it looks for a file of
// that name, so there the extension is the object at the end of this file. Later Shells import
// extension.js as a module and never read this. Both load the same adapter.js, each time from
// a copy named after its contents.

/* exported extension */

const {Gio, GLib} = imports.gi;

const LOADER_PATH = '/org/keyway/Loader';
const LOADER_ERROR = 'org.keyway.Loader.Failed';
const ADAPTER_FILE = 'adapter.js';
const COPY_DIRECTORY = 'keyway';
const COPY_DIRECTORY_MODE = 0o700;

// Reached through the Shell's own bus name, which outlives every adapter.
const LOADER_XML = `
<node>
  <interface name="org.keyway.Loader">
    <method name="Reload"/>
  </interface>
</node>`;

class Loader {
    // The details are the Shell's record of this extension, with its directory and identifier.
    constructor(details) {
        this._details = details;
    }

    enable() {
        this._dbus = Gio.DBusExportedObject.wrapJSObject(LOADER_XML, this);
        this._dbus.export(Gio.DBus.session, LOADER_PATH);

        this._load().catch(error => logError(error, this._details.uuid));
    }

    disable() {
        this._dbus.unexport();
        this._dbus = null;

        this._adapter?.destroy();
        this._adapter = null;
    }

    // Answers once the adapter now on disk is the one running, or with why it is not.
    ReloadAsync(_parameters, invocation) {
        this._load().then(
            () => invocation.return_value(null),
            error => invocation.return_dbus_error(LOADER_ERROR, error.message));
    }

    // A failed import leaves the running adapter in place.
    async _load() {
        const {default: Adapter} = await import(this._copyAdapter().get_uri());

        // Disabled while the import was under way.
        if (!this._dbus)
            return;

        this._adapter?.destroy();
        this._adapter = null;
        this._adapter = new Adapter();
    }

    // Returns a copy of the adapter in the user's runtime directory, named after its checksum.
    _copyAdapter() {
        const [, contents] = this._details.dir.get_child(ADAPTER_FILE).load_contents(null);
        const checksum = GLib.compute_checksum_for_data(GLib.ChecksumType.SHA256, contents);
        const directory = GLib.build_filenamev([GLib.get_user_runtime_dir(), COPY_DIRECTORY]);
        const copy = Gio.File.new_for_path(
            GLib.build_filenamev([directory, `adapter-${checksum}.js`]));

        GLib.mkdir_with_parents(directory, COPY_DIRECTORY_MODE);
        copy.replace_contents(contents, null, false, Gio.FileCreateFlags.NONE, null);

        return copy;
    }
}

// The Shell calls init once per login and then enables and disables what it returns.
var extension = {init: details => new Loader(details)};
