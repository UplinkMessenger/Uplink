package com.infamousvague.ghostmessaging

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import android.widget.ArrayAdapter
import android.widget.ListView

/** Launcher reconfiguration. Only opaque public-destination hashes are saved. */
class WidgetChoice : Activity() {
    private var shown=false
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setResult(RESULT_CANCELED)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val id=intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,AppWidgetManager.INVALID_APPWIDGET_ID)
        val component=AppWidgetManager.getInstance(this).getAppWidgetInfo(id)?.provider
        val kind=WidgetCatalog.all.firstOrNull { component != null && it.provider.name==component.className && component.packageName==packageName }
        if (kind == null) { finish(); return }
        val prefs = GhostWidgets.preferences(this)
        var selection = prefs.getString("pick$id", "").orEmpty()
        fun menuState() = widgetMenu(kind.key, AppLock.isSet(this), GhostWidgets.showWords(this), selection)
        fun complete() {
            setResult(RESULT_OK,Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,id))
            GhostWidgets.refresh(this)
            finish()
        }
        val initial = menuState() ?: return finish()
        if (!initial.show) return complete()
        GhostWidgets.choices(applicationContext,kind.key){ rows->
            if(isFinishing||isDestroyed)return@choices
            val options = menuState()
            if (rows.isEmpty() || options == null || !options.show) return@choices complete()
            val menu = ListView(this)
            val multiple = options.multiple
            val checked = options.checked
            val labels=listOf(if(multiple)"Save selected networks" else "Automatic") + rows.map{
                if(kind.key=="space") "${it.name} · ${it.text}" else it.name
            }
            menu.choiceMode=if(multiple)ListView.CHOICE_MODE_MULTIPLE else ListView.CHOICE_MODE_SINGLE
            menu.adapter=ArrayAdapter(this,if(multiple)android.R.layout.simple_list_item_multiple_choice else android.R.layout.simple_list_item_single_choice,labels)
            for((i,r)in rows.withIndex())menu.setItemChecked(i+1,r.tap in checked)
            menu.setOnItemClickListener { _, _, index, _ ->
                val pick = widgetPick(kind.key, selection, rows.getOrNull(index - 1)?.tap) ?: return@setOnItemClickListener
                if (pick.save) {
                    prefs.edit().putString("pick$id", pick.selection).apply()
                    complete()
                } else {
                    selection = pick.selection.orEmpty()
                }
            }
            setContentView(menu)
            shown=true
        }
    }

    override fun onStop() {
        super.onStop()
        if(shown&&!isChangingConfigurations)finish()
    }
}
