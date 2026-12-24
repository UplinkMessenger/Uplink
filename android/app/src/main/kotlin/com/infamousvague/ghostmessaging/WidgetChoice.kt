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
        if(kind==null || kind.key !in setOf("space","map","networks","lounge")) { finish(); return }
        fun complete() {
            setResult(RESULT_OK,Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,id))
            GhostWidgets.refresh(this)
            finish()
        }
        if(AppLock.isSet(this)||!GhostWidgets.showWords(this)){complete();return}
        GhostWidgets.choices(applicationContext,kind.key){ rows->
            if(isFinishing||isDestroyed)return@choices
            if(rows.isEmpty()||AppLock.isSet(this)){complete();return@choices}
            val menu=ListView(this)
            val multiple=kind.key=="networks"
            val prefs=GhostWidgets.preferences(this)
            val checked=prefs.getString("pick$id","").orEmpty().split(",").filter{it.isNotEmpty()}.toMutableList()
            val labels=listOf(if(multiple)"Save selected networks" else "Automatic") + rows.map{
                if(kind.key=="space") "${it.name} · ${it.text}" else it.name
            }
            menu.choiceMode=if(multiple)ListView.CHOICE_MODE_MULTIPLE else ListView.CHOICE_MODE_SINGLE
            menu.adapter=ArrayAdapter(this,if(multiple)android.R.layout.simple_list_item_multiple_choice else android.R.layout.simple_list_item_single_choice,labels)
            for((i,r)in rows.withIndex())menu.setItemChecked(i+1,r.tap in checked)
            menu.setOnItemClickListener { _,_,index,_->
                if(index>0&&multiple){
                    val token=rows[index-1].tap
                    if(!checked.remove(token))checked.add(token)
                }else{
                    val pick=if(multiple)checked.joinToString(",") else rows.getOrNull(index-1)?.tap
                    prefs.edit().putString("pick$id",pick).apply()
                    complete()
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
