param(
    [string]$Title   = 'OTClient',
    [string]$Message = 'Alert'
)

# Native Windows toast using the WinRT ToastNotificationManager.
# No external module install (no BurntToast required).

[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType=WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType=WindowsRuntime]

$template = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent(
    [Windows.UI.Notifications.ToastTemplateType]::ToastText02
)
$nodes = $template.GetElementsByTagName('text')
[void]$nodes.Item(0).AppendChild($template.CreateTextNode($Title))
[void]$nodes.Item(1).AppendChild($template.CreateTextNode($Message))

$toast = [Windows.UI.Notifications.ToastNotification]::new($template)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('OTClient').Show($toast)
