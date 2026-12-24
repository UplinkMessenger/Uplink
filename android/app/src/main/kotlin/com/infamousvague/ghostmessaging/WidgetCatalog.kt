// Every home screen widget Uplink offers: its key, its provider class and its name. A new one also needs a receiver in
// AndroidManifest.xml, a res/xml/widget_<key>.xml, and its rows from lib/ui/tldr/home_widgets.dart under the same key.
package com.infamousvague.ghostmessaging

internal data class WidgetKind(val key: String, val provider: Class<out HomeProvider>, val label: Int)

internal object WidgetCatalog {
    val all = listOf(
        WidgetKind("brief", BriefWidget::class.java, R.string.widget_brief_name),
        WidgetKind("unread", UnreadWidget::class.java, R.string.widget_unread_name),
        WidgetKind("people", PeopleWidget::class.java, R.string.widget_people_name),
        WidgetKind("replies", RepliesWidget::class.java, R.string.widget_replies_name),
        WidgetKind("mentions", MentionsWidget::class.java, R.string.widget_mentions_name),
        WidgetKind("drafts", DraftsWidget::class.java, R.string.widget_drafts_name),
        WidgetKind("space", SpaceWidget::class.java, R.string.widget_space_name),
        WidgetKind("lounge", LoungeWidget::class.java, R.string.widget_lounge_name),
        WidgetKind("rewind", RewindWidget::class.java, R.string.widget_rewind_name),
        WidgetKind("changes", ChangesWidget::class.java, R.string.widget_changes_name),
        WidgetKind("next", UpcomingWidget::class.java, R.string.widget_next_name),
        WidgetKind("followups", FollowUpsWidget::class.java, R.string.widget_followups_name),
        WidgetKind("networks", NetworksWidget::class.java, R.string.widget_networks_name),
        WidgetKind("chats", ChatsWidget::class.java, R.string.widget_chats_name),
        WidgetKind("map", ChatMapWidget::class.java, R.string.widget_map_name),
    )
}

class BriefWidget : HomeProvider()
class UnreadWidget : HomeProvider()
class PeopleWidget : HomeProvider()
class RepliesWidget : HomeProvider()
class MentionsWidget : HomeProvider()
class DraftsWidget : HomeProvider()
class SpaceWidget : HomeProvider()
class LoungeWidget : HomeProvider()
class RewindWidget : HomeProvider()
class ChangesWidget : HomeProvider()
class UpcomingWidget : HomeProvider()
class FollowUpsWidget : HomeProvider()
class NetworksWidget : HomeProvider()
class ChatsWidget : HomeProvider()
class ChatMapWidget : HomeProvider()
