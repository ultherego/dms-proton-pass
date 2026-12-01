import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services

Item {
    id: root

    property var pluginService: null
    property string pluginId: "protonPass"
    property string trigger: "pp"
    property int clearAfter: 45

    signal itemsChanged

    // Logins without secrets: {share, id, title, vault, user, hasTotp, urls}
    property var entries: []
    property bool loading: false
    property string errorText: ""
    property bool locked: false
    property double loadedAt: 0
    readonly property int refreshMs: 5 * 60 * 1000
    // The session can be locked outside the plugin (pass-cli in a terminal, idle
    // timeout). DMS has no "launcher opened" hook, so the cached list is shown
    // only if the session was confirmed in the last verifyMs; otherwise it is
    // checked again first.
    property double verifiedAt: 0
    readonly property int verifyMs: 10 * 1000
    readonly property string helper: Qt.resolvedUrl("ppass.sh").toString().replace(/^file:\/\//, "")

    Component.onCompleted: {
        if (pluginService)
        {
            trigger = pluginService.loadPluginData(pluginId, "trigger", "pp");
            clearAfter = pluginService.loadPluginData(pluginId, "clearAfter", 45);
        }
        // The vaults are read on first use of the trigger, not at shell start.
    }

    // Translated via translations/<locale>.json (system language), English fallback.
    function tr(term) {
        return I18n.trFor(pluginId, term);
    }

    function notify(summary, body, icon, critical) {
        const cmd = ["dms", "notify", "-a", "Proton Pass", "-e"];
        if (icon)
            cmd.push("-i", icon);
        cmd.push("-t", String(currentNotifyMs()));
        if (critical)
            cmd.push("-u", "critical");
        cmd.push(summary);
        if (body)
            cmd.push(body);
        Quickshell.execDetached(cmd);
    }

    function refresh() {
        if (loading)
            return;
        loading = true;
        listProc.running = true;
    }

    function notifyLauncher() {
        itemsChanged();
        if (pluginService && typeof pluginService.requestLauncherUpdate === "function")
            pluginService.requestLauncherUpdate(pluginId);
    }

    Process {
        id: listProc
        command: [root.helper, "list"]
        stdout: StdioCollector {
            id: listOut
        }
        stderr: StdioCollector {
            id: listErr
        }
        onExited: code => {
            root.loading = false;
            root.locked = (code === 3);
            if (root.locked) {
                root.entries = [];
                root.errorText = "";
            } else if (code === 0) {
                try {
                    root.entries = JSON.parse(listOut.text);
                    root.errorText = "";
                    root.loadedAt = Date.now();
                    root.verifiedAt = root.loadedAt;
                } catch (e) {
                    root.errorText = root.tr("Failed to parse item list: %1").arg(e);
                }
            } else {
                root.errorText = (listErr.text || root.tr("pass-cli failed")).trim();
            }
            root.notifyLauncher();
        }
    }

    function forgetEntries() {
        entries = [];
        locked = true;
        loadedAt = 0;
        verifiedAt = 0;
    }

    Process {
        id: checkProc
        command: [root.helper, "check"]
        stderr: StdioCollector {
            id: checkErr
        }
        onExited: code => {
            if (code === 0) {
                root.verifiedAt = Date.now();
            } else if (code === 3) {
                root.forgetEntries();
            } else {
                root.entries = [];
                root.loadedAt = 0;
                root.errorText = (checkErr.text || root.tr("pass-cli failed")).trim();
            }
            root.notifyLauncher();
        }
    }

    // Unlock / lock run as processes so we can refresh the list when they finish.
    Process {
        id: sessionProc
        property string mode: ""
        stderr: StdioCollector {
            id: sessionErr
        }
        onExited: code => {
            if (code === 0) {
                if (mode === "unlock") {
                    root.locked = false;
                    root.loadedAt = 0;
                    root.refresh();
                    // Reopen the launcher on this plugin so the user can continue searching.
                    Quickshell.execDetached(["dms", "ipc", "call", "spotlight", "openQuery", root.trigger + " "]);
                    root.notify(root.tr("Session unlocked"), "", "changes-allow", false);
                } else {
                    root.notify(root.tr("Session locked"), "", "changes-prevent", false);
                }
            } else {
                root.notify(mode === "unlock" ? root.tr("Unlock failed") : root.tr("Lock failed"), (sessionErr.text || "").trim(), "", true);
            }
        }
    }

    function runSession(mode) {
        if (sessionProc.running)
            return;
        if (mode === "lock")
            forgetEntries(); // Forget titles/usernames as soon as the session is locked.
        sessionProc.mode = mode;
        sessionProc.command = ["sh", "-c", 'sleep 0.3; exec "$0" "$1"', root.helper, mode];
        sessionProc.running = true;
    }

    function getItems(query) {
        if (!loading && !locked && Date.now() - loadedAt > refreshMs)
            refresh();

        if (locked)
            return [{
                    name: root.tr("Proton Pass: session locked"),
                    icon: "material:lock",
                    comment: root.tr("Press Enter and type your lock code to unlock"),
                    action: "unlock",
                    categories: ["Proton Pass"]
                }];

        if (errorText)
            return [{
                    name: root.tr("Proton Pass: error"),
                    icon: "material:error",
                    comment: errorText,
                    action: "refresh",
                    categories: ["Proton Pass"]
                }];

        if (entries.length > 0 && Date.now() - verifiedAt > verifyMs) {
            if (!checkProc.running && !loading)
                checkProc.running = true;
            return [{
                    name: root.tr("Checking Proton Pass session…"),
                    icon: "material:hourglass_empty",
                    comment: root.tr("pass-cli is checking the session"),
                    action: "refresh",
                    categories: ["Proton Pass"]
                }];
        }

        if (entries.length === 0)
            return [{
                    name: loading ? root.tr("Loading Proton Pass vaults…") : root.tr("No logins found"),
                    icon: "material:hourglass_empty",
                    comment: loading ? root.tr("pass-cli is fetching items") : root.tr("Press Enter to refresh"),
                    action: "refresh",
                    categories: ["Proton Pass"]
                }];

        const words = (query || "").toLowerCase().split(/\s+/).filter(w => w.length > 0);
        const matches = entries.filter(e => {
            const hay = [e.title, e.user, e.vault].concat(e.urls || []).join(" ").toLowerCase();
            return words.every(w => hay.includes(w));
        });

        return matches.slice(0, 50).map(e => ({
                    id: "pp:" + e.share + ":" + e.id,
                    name: e.title,
                    icon: "material:key",
                    comment: [e.user, e.vault, e.hasTotp ? "OTP" : ""].filter(s => s).join("  ·  "),
                    action: "copy:password",
                    // Replaces DMS's default "Select" primary action (Enter = copy password).
                    primaryAction: {
                        name: root.tr("Copy password"),
                        icon: "key",
                        action: "execute"
                    },
                    categories: ["Proton Pass"],
                    keywords: [e.user].concat(e.urls || []),
                    share: e.share,
                    iid: e.id,
                    title: e.title,
                    hasTotp: e.hasTotp,
                    hasUser: !!e.user
                }));
    }

    // Notification time in ms for `dms notify -t` (setting in seconds, 0..10;
    // 0 = -1, the DMS default). Read on every notification, so a change applies at once.
    function currentNotifyMs() {
        const v = pluginService ? Number(pluginService.loadPluginData(pluginId, "notifyTime", 1)) : 1;
        if (isNaN(v))
            return 1000;
        const s = Math.max(0, Math.min(10, Math.round(v)));
        return s === 0 ? -1 : s * 1000;
    }

    // Read at copy time, so a change in the settings applies at once.
    function currentClearAfter() {
        const v = pluginService ? Number(pluginService.loadPluginData(pluginId, "clearAfter", clearAfter)) : clearAfter;
        return isNaN(v) ? 45 : Math.max(10, Math.min(300, Math.round(v)));
    }

    function copyField(item, field) {
        if (!item || !item.share || !item.iid)
            return;
        const copied = {
            user: tr("Username copied"),
            password: tr("Password copied"),
            totp: tr("OTP code copied")
        };
        // Arguments are passed positionally, never interpolated into the script.
        // A process (not execDetached) so a failed copy can drop the cached list.
        const proc = copyComponent.createObject(root, {
            command: ["sh", "-c",
                'err=$(mktemp); trap \'rm -f "$err"\' EXIT;'
                + ' if PPASS_CLEAR_AFTER="$7" "$0" copy "$1" "$2" "$3" 2>"$err";'
                + ' then dms notify -a "Proton Pass" -e -t "$8" -i dialog-password "$4" "$5";'
                + ' else dms notify -a "Proton Pass" -e -t "$8" -u critical "$6" "$(cat "$err")"; exit 1; fi',
                root.helper, item.share, item.iid, field, copied[field], item.title, tr("Copy failed"), String(currentClearAfter()), String(currentNotifyMs())]
        });
        proc.running = true;
    }

    Component {
        id: copyComponent
        Process {
            onExited: code => {
                // The copy may have failed on a lock (or a cancelled unlock):
                // check the session again before showing the list next time.
                if (code !== 0)
                    root.verifiedAt = 0;
                destroy();
            }
        }
    }

    function executeItem(item) {
        if (!item)
            return;
        if (item.action === "unlock") {
            runSession("unlock");
            return;
        }
        if (item.action === "refresh") {
            loadedAt = 0;
            verifiedAt = 0;
            errorText = "";
            refresh();
            return;
        }
        copyField(item, "password");
    }

    function getContextMenuActions(item) {
        if (!item || !item.iid)
            return [];
        // "Copy password" is the primary action (Enter), see getItems().
        const actions = [];
        if (item.hasUser)
            actions.push({
                icon: "person",
                text: root.tr("Copy username"),
                closeLauncher: true,
                action: () => copyField(item, "user")
            });
        if (item.hasTotp)
            actions.push({
                icon: "pin",
                text: root.tr("Copy OTP"),
                closeLauncher: true,
                action: () => copyField(item, "totp")
            });
        actions.push({
            icon: "lock",
            text: root.tr("Lock now"),
            closeLauncher: true,
            action: () => runSession("lock")
        });
        actions.push({
            icon: "refresh",
            text: root.tr("Refresh list"),
            closeLauncher: false,
            action: () => {
                loadedAt = 0;
                refresh();
            }
        });
        return actions;
    }

    onTriggerChanged: {
        if (pluginService)
            pluginService.savePluginData(pluginId, "trigger", trigger);
    }
}
