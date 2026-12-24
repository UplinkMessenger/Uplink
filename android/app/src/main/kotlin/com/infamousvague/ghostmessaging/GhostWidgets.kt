// Keeps the home screen widgets up to date. Dart sends what they show (lib/ui/tldr/home_widgets.dart); it is kept
// encrypted here, so a widget can be drawn again while the app is closed, and WidgetArt.kt draws it.
package com.infamousvague.ghostmessaging

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.widget.RemoteViews
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

private const val WIDGET_ACTION = "com.infamousvague.ghostmessaging.WIDGET"
internal fun Intent.removeWidgetAction(): Intent = setAction(Intent.ACTION_MAIN).setData(null).apply {
    removeExtra("widgetKey")
}

abstract class HomeProvider : AppWidgetProvider() {
    private fun update(context: Context) {
        MainActivity.widgetsChanged()
        val pending = goAsync()
        GhostWidgets.refresh(context) { pending.finish() }
    }
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = update(context)
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = update(context)
    override fun onDeleted(context: Context, ids: IntArray) {
        val prefs = GhostWidgets.preferences(context).edit()
        for (id in ids) prefs.remove("pick$id")
        prefs.apply()
        update(context)
    }
    override fun onDisabled(context: Context) = update(context)
}

/** One serial writer. An old redraw cannot finish after a privacy change and replace its redacted view. */
object GhostWidgets {
    private const val CACHE = "launcher_snapshot_v1"
    private val worker = Executors.newSingleThreadExecutor()
    private val queued = AtomicBoolean()
    internal fun preferences(context: Context) = context.getSharedPreferences("widget_layout", Context.MODE_PRIVATE)
    fun showWords(context: Context): Boolean =
        AppLock.showWords(context.getSharedPreferences("ui", Context.MODE_PRIVATE), widget = true)

    private fun providers(context: Context): Map<WidgetKind, IntArray> {
        val manager = AppWidgetManager.getInstance(context)
        return WidgetCatalog.all.associateWith {
            manager.getAppWidgetIds(ComponentName(context, it.provider))
        }.filterValues { it.isNotEmpty() }
    }

    fun installed(context: Context): List<String> = providers(context).keys.map { it.key }

    fun publish(context: Context, data: String?) {
        val app = context.applicationContext
        worker.execute {
            val payload = data?.takeIf { it.length <= 600_000 && showWords(app) && installed(app).isNotEmpty() }
            try {
                AccountVault.keep(app, CACHE, payload.orEmpty())
                redraw(app, payload)
            } catch (_: Exception) {
                // A broken Keystore must not leave a previous user's words on screen.
                runCatching { AccountVault.keep(app, CACHE, "") }
                redraw(app, null)
            }
        }
    }

    fun refresh(context: Context, done: (() -> Unit)? = null) {
        val app = context.applicationContext
        if (!queued.compareAndSet(false,true)) {
            if (done != null) worker.execute { done() }
            return
        }
        worker.execute {
            queued.set(false)
            try {
                if (installed(app).isEmpty() || !showWords(app)) {
                    runCatching { AccountVault.keep(app,CACHE,"") }
                    redraw(app,null)
                } else {
                    val saved = runCatching { AccountVault.read(app,CACHE) }.getOrNull()
                    val fresh = widgetSnapshot(saved, System.currentTimeMillis())
                    if (saved != null && fresh == null) runCatching { AccountVault.keep(app,CACHE,"") }
                    redraw(app, fresh)
                }
            } catch (_: Exception) {
                runCatching { redraw(app, null) }
            } finally {
                done?.invoke()
            }
        }
    }

    internal fun choices(context: Context, kind: String, ready: (List<JSONObject>) -> Unit) {
        worker.execute {
            val rows = runCatching {
                if (!showWords(context)) emptyList()
                else JSONObject(widgetSnapshot(AccountVault.read(context,CACHE), System.currentTimeMillis()) ?: "{}").rows(kind)
            }.getOrDefault(emptyList())
            android.os.Handler(context.mainLooper).post { ready(if (showWords(context)) rows else emptyList()) }
        }
    }

    // Only update threads already admitted by the dashboard. Never expand
    // this list from the unfiltered SMS store while the app is suspended.
    private fun local(context: Context, data: JSONObject) {
        val chats = data.rows("chats") + data.rows("people")
        val tracked = data.rows("localUnread")
        if (tracked.isEmpty() && chats.none { it.has("thread") }) return
        val items = Store(context).conversationsPage(limit = 80, heard = false)["items"] as? List<*> ?: return
        val live = items.filterIsInstance<Map<*,*>>().associateBy { it["id"] }
        fun unread(thread: Long): Boolean? {
            val c = live[thread] ?: return null
            return c["unread"] == true && c["archived"] != true && c["blocked"] != true
        }
        for (row in chats) {
            if (row.has("thread") && unread(row.getLong("thread")) == false) row.remove("count")
        }
        for (group in data.rows("unread")) {
            val delta = tracked.filter { it.name == group.name }.sumOf {
                val now = unread(it.getLong("thread"))
                if (now == null) 0 else (if (now) 1 else 0) - it.count
            }
            group.put("count", (group.count + delta).coerceAtLeast(0))
        }
    }

    private fun redraw(context: Context, payload: String?) {
        val active = providers(context)
        if (active.isEmpty()) return
        val manager = AppWidgetManager.getInstance(context)
        val data = runCatching { JSONObject(payload ?: "{}") }.getOrDefault(JSONObject())
        if (showWords(context) && active.keys.any { it.key in setOf("unread","chats","people") }) {
            runCatching { local(context,data) }
        }
        for ((kind,ids) in active) for (id in ids) {
            try {
                val visible = showWords(context)
                val rows = widgetRows(data,kind.key,preferences(context).getString("pick$id",null),System.currentTimeMillis(),visible)
                val rendered = views(context,manager,id,kind,rows,visible,data.has(kind.key))
                val safe = if (visible && !showWords(context)) views(context,manager,id,kind,emptyList(),false) else rendered
                manager.updateAppWidget(id,safe)
            } catch (_: Exception) {
                val fallback = RemoteViews(context.packageName,R.layout.widget_loading)
                fallback.setOnClickPendingIntent(R.id.widget_loading,open(context,"dashboard"))
                runCatching { manager.updateAppWidget(id,fallback) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun views(context: Context, manager: AppWidgetManager, id: Int, kind: WidgetKind, rows: List<JSONObject>, visible: Boolean, ready: Boolean = false): RemoteViews {
        val options = manager.getAppWidgetOptions(id)
        val sizes = if (Build.VERSION.SDK_INT>=31)
            options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES).orEmpty().distinct().take(4)
        else emptyList()
        fun draw(w: Float,h: Float) = WidgetArt(context,kind,rows,visible,w.coerceIn(104f,520f),h.coerceIn(48f,264f),sizes.size.coerceAtLeast(1),ready).render()
        if (Build.VERSION.SDK_INT>=31 && sizes.isNotEmpty()) return RemoteViews(sizes.associateWith { draw(it.width,it.height) })
        val minW=options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH,250).toFloat()
        val maxW=options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH,minW.toInt()).toFloat()
        val minH=options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT,140).toFloat()
        val maxH=options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT,minH.toInt()).toFloat()
        return if(minW==maxW && minH==maxH) draw(minW,minH) else RemoteViews(draw(maxW,minH),draw(minW,maxH))
    }

    // Only immutable launcher intents can resolve a home action through the exported activity.
    private fun key(context: Context): String = synchronized(this) {
        val prefs=preferences(context)
        prefs.getString("key",null) ?: UUID.randomUUID().toString().also { prefs.edit().putString("key",it).apply() }
    }
    internal fun open(context: Context, target: String): PendingIntent {
        val intent = Intent(context,MainActivity::class.java).apply {
            action=WIDGET_ACTION
            data=Uri.Builder().scheme("uplink-widget").authority("open").appendPath(target).build()
            putExtra("widgetKey",key(context))
            flags=Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(context,0,intent,PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
    internal fun target(context: Context,intent: Intent): String? {
        if (intent.action!=WIDGET_ACTION || (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)!=0 ||
            intent.getStringExtra("widgetKey")!=key(context)) return null
        return intent.data?.lastPathSegment
    }
}
