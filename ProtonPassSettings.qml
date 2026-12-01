import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "protonPass"

    StyledText {
        width: parent.width
        text: I18n.trFor("protonPass", "Proton Pass")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("protonPass", "Search your Proton Pass logins from the launcher and copy the username, password or OTP code. Requires pass-cli to be installed and logged in (pass-cli login).")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    StringSetting {
        settingKey: "trigger"
        label: I18n.trFor("protonPass", "Trigger")
        description: I18n.trFor("protonPass", "Text typed in the launcher to show Proton Pass items")
        placeholder: "pp"
        defaultValue: "pp"
    }

    SliderSetting {
        settingKey: "clearAfter"
        label: I18n.trFor("protonPass", "Clear clipboard after")
        description: I18n.trFor("protonPass", "Copied passwords and OTP codes are removed from the clipboard after this time, unless something else was copied meanwhile")
        defaultValue: 45
        minimum: 10
        maximum: 300
        unit: "s"
        startIcon: "timer"
    }

    SliderSetting {
        settingKey: "notifyTime"
        label: I18n.trFor("protonPass", "Notification time")
        description: I18n.trFor("protonPass", "How long the plugin's notifications stay on screen; 0 uses the DMS notification settings")
        defaultValue: 1
        minimum: 0
        maximum: 10
        unit: "s"
        startIcon: "notifications"
    }
}
