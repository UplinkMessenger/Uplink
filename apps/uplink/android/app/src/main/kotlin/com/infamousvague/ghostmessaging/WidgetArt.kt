package com.infamousvague.ghostmessaging

import android.content.Context
import android.graphics.*
import android.net.Uri
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.text.format.DateFormat
import android.widget.RemoteViews
import androidx.core.graphics.PathParser
import org.json.JSONObject
import java.util.Date
import kotlin.math.*

/**
 * Draw the same geometry on launchers with different font defaults. Each
 * destination is also a native, labelled, independently focusable touch target.
 * All variants for a single widget share a conservative bitmap budget.
 */
internal class WidgetArt(
    private val context: Context, private val kind: WidgetKind, private val rows: List<JSONObject>,
    private val visible: Boolean, width: Float, height: Float, variants: Int, private val ready: Boolean = true
) {
    private val size = widgetSize(width,height)
    private val wide = size == WidgetSize.FULL || size == WidgetSize.STRIP
    private val tall = size == WidgetSize.FULL || size == WidgetSize.SQUARE
    private val full = size == WidgetSize.FULL
    private val narrow = size == WidgetSize.COMPACT
    private val w = if (wide) 350f else 169f
    private val h = if (tall) 192f else 90f
    private val fit = WidgetFit(width, height, w, h)
    private val pad = if (wide) 18f else 14f
    private val scale = min(2.6f,sqrt(380000f / (variants*w*h)))
    private val image = Bitmap.createBitmap((w*scale).roundToInt(),(h*scale).roundToInt(),Bitmap.Config.ARGB_8888)
    private val canvas = Canvas(image).apply { scale(scale,scale) }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val letters = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val fg = 0xfff5f5f8.toInt()
    private val grey = 0xffb9b8c4.toInt()
    private val purple = 0xffbcb5ff.toInt()
    private val green = 0xff86e3ba.toInt()
    private val amber = 0xffffbe88.toInt()
    private val base = 0xff19191c.toInt()
    private val palette = intArrayOf(purple,green,amber,0xff93cdff.toInt(),0xffe4a9dc.toInt())
    private val title = context.getString(kind.label)
    private val first get() = rows.first()
    private val now = System.currentTimeMillis()
    private val taps = mutableListOf<List<WidgetAction>>()
    private val dashboard = WidgetAction("dashboard",title)
    private val allChats = WidgetAction("messages","All chats")
    private val compose = WidgetAction("compose","New chat")
    private companion object {
        // Draws are serialized on GhostWidgets' worker. Share immutable resources
        // between launcher instances and orientation variants.
        var paths: JSONObject? = null
        val fonts = mutableMapOf<Int,Typeface>()
    }
    private val marks by lazy {
        paths ?: JSONObject(context.resources.openRawResource(R.raw.widget_marks).bufferedReader().use {
            it.readText()
        }).also { paths = it }
    }
    private val regular by lazy { font(480) }
    private val bold by lazy { font(640) }

    private fun font(weight: Int) = fonts.getOrPut(weight) { runCatching {
        Typeface.Builder(context.assets,"flutter_assets/assets/fonts/InterVariable-latin.ttf")
            .setFontVariationSettings("'wght' $weight").build()
    }.getOrNull() ?: Typeface.create(Typeface.DEFAULT,weight,false) }

    private inline fun fixedShape(x: Float, y: Float, draw: () -> Unit) {
        canvas.save()
        canvas.scale(fit.x, fit.y, x, y)
        draw()
        canvas.restore()
    }

    private fun drawText(value: String,x: Float,y: Float,max: Float,sp: Float=14f,color: Int=fg,
                         strong: Boolean=false,lines: Int=1,center: Boolean=false) {
        if (value.isBlank() || max<=0) return
        letters.apply {
            typeface=if(strong) bold else regular
            textSize=sp*context.resources.configuration.fontScale.coerceIn(.92f,1.10f)
            this.color=color
        }
        val width = (max / fit.x).toInt().coerceAtLeast(1)
        val layout=StaticLayout.Builder.obtain(value,0,value.length,letters,width)
            .setIncludePad(false).setMaxLines(lines).setEllipsize(TextUtils.TruncateAt.END)
            .setAlignment(if(center) Layout.Alignment.ALIGN_CENTER else Layout.Alignment.ALIGN_NORMAL).build()
        fixedShape(x, y) {
            canvas.translate(if (center) x-width/2f else x, y-layout.height/2f)
            layout.draw(canvas)
        }
    }

    private fun dot(x:Float,y:Float,r:Float,color:Int) {
        paint.color=color
        fixedShape(x, y) { canvas.drawCircle(x,y,r,paint) }
    }

    private fun box(x:Float,y:Float,width:Float,height:Float,radius:Float,color:Int) {
        paint.color=color
        if (width == height) {
            fixedShape(x+width/2, y+height/2) { canvas.drawRoundRect(x,y,x+width,y+height,radius,radius,paint) }
        } else {
            canvas.drawRoundRect(x,y,x+width,y+height,radius*fit.x,radius*fit.y,paint)
        }
    }

    private fun mark(name:String,x:Float,y:Float,side:Float,color:Int=purple,fill:Boolean=false) {
        val d=marks.optJSONObject(name)?.optString("d")?:return
        val path=runCatching { PathParser.createPathFromPathData(d) }.getOrNull()?:return
        canvas.save()
        canvas.scale(fit.x, fit.y, x, y)
        canvas.translate(x-side/2,y-side/2)
        canvas.scale(side/24,side/24)
        paint.apply {
            this.color=color
            style=if(fill) Paint.Style.FILL else Paint.Style.STROKE
            strokeCap=Paint.Cap.ROUND
            strokeJoin=Paint.Join.ROUND
            strokeWidth=1.85f
        }
        canvas.drawPath(path,paint)
        paint.style=Paint.Style.FILL
        canvas.restore()
    }

    private fun icon(name:String,x:Float,y:Float,side:Float=19f,color:Int=purple) =
        mark("icon_$name",x,y,side,color,name=="play")

    private fun logo(x:Float,y:Float,side:Float=30f) {
        val drawable=context.getDrawable(R.mipmap.ic_launcher_monochrome)?.mutate() ?: return
        val r=(side*.83f).roundToInt()
        drawable.setTint(fg)
        drawable.setBounds(x.toInt()-r,y.toInt()-r,x.toInt()+r,y.toInt()+r)
        fixedShape(x, y) { drawable.draw(canvas) }
    }

    private fun brand(id:String,x:Float,y:Float,r:Float) {
        if(id=="uplink"){logo(x,y,2*r);return}
        val entry=marks.optJSONObject(id)
        if(entry==null){
            dot(x,y,r,0xff464354.toInt())
            if(id=="text") icon("chat",x,y,1.3f*r,fg)
            else drawText(id.take(1).uppercase(),x,y,2*r,r,fg,true,center=true)
            return
        }
        val color=Color.parseColor(entry.getString("color"))
        dot(x,y,r,if(id=="telegram")fg else color)
        mark(id,x,y,if(id=="telegram")2*r else 1.56f*r,if(id=="telegram")color else fg,true)
    }

    private fun avatar(row:JSONObject,x:Float,y:Float,r:Float=20f,badge:Boolean=true) {
        val uri=row.optString("photo")
        val face=if(uri.startsWith("content://com.android.contacts/")) runCatching {
            context.contentResolver.loadThumbnail(Uri.parse(uri),android.util.Size(112,112),null)
        }.getOrNull() else null
        dot(x,y,r+2,base)
        if(face!=null){
            val side=min(face.height,face.width)
            val l=(face.width-side)/2
            val t=(face.height-side)/2
            fixedShape(x, y) {
                canvas.clipPath(Path().apply { addCircle(x,y,r,Path.Direction.CW) })
                canvas.drawBitmap(face,Rect(l,t,l+side,t+side),RectF(x-r,y-r,x+r,y+r),paint)
            }
        }else{
            val tone=palette[Math.floorMod(row.name.hashCode(),palette.size)]
            dot(x,y,r,(tone and 0xffffff) or 0x33000000)
            val initials=row.name.split(' ').filter { it.isNotBlank() }.take(2).joinToString("") {
                it.substring(0,it.offsetByCodePoints(0,1))
            }
            drawText(initials.uppercase(),x,y,r*1.9f,r*.72f,tone,true,center=true)
        }
        if(badge && row.network !in listOf("","uplink","text")){
            val bx = x + r*.75f*fit.x
            val by = y + r*.7f*fit.y
            dot(bx,by,r*.46f+1,base)
            brand(row.network,bx,by,r*.4f)
        }
    }

    private fun header(text:String,icon:String,detail:String="",color:Int=purple) {
        val y=27f
        if(icon.isNotEmpty())this.icon(icon,pad+9,y,19f,color)
        val left=if(icon.isEmpty())pad else pad+27
        drawText(text,left,y,w-left-pad-(if(detail.isEmpty())0 else 92),15f,fg,true)
        if(detail.isNotEmpty()) drawText(detail,w-pad-41,y,90f,12f,grey,center=true)
    }

    private fun time(at:Long):String = if(at<=0) "" else if (android.text.format.DateUtils.isToday(at))
        DateFormat.getTimeFormat(context).format(Date(at)) else DateFormat.format("MMM d",at).toString()

    fun render():RemoteViews {
        val glow=when(kind.key){
            "brief","map"->0xff393450.toInt()
            "lounge","next"->0xff214239.toInt()
            "changes"->0xff402f28.toInt()
            else->base
        }
        paint.shader=LinearGradient(w,0f,w*.4f,h,glow,base,Shader.TileMode.CLAMP)
        canvas.drawRoundRect(0f,0f,w,h,25f*fit.x,25f*fit.y,paint)
        paint.shader=null
        if (!visible || rows.isEmpty()) empty() else when(kind.key){
            "brief"->brief()
            "unread"->unread()
            "people"->people()
            "networks"->networks()
            "lounge"->lounge()
            "space"->space()
            "rewind"->rewind()
            "changes"->change()
            "map"->chatMap()
            "mentions"->mention()
            else->conversations()
        }
        if(taps.isEmpty()) taps.add(listOf(rows.firstOrNull()?.action()?:dashboard))
        val pkg=context.packageName
        return RemoteViews(pkg,R.layout.widget_surface).apply {
            setImageViewBitmap(R.id.home_image,image)
            removeAllViews(R.id.home_actions)
            for(group in taps){
                val row=RemoteViews(pkg,R.layout.widget_action_row)
                for(action in group){
                    val cell=RemoteViews(pkg,R.layout.widget_action)
                    cell.setContentDescription(R.id.home_action,action.description)
                    cell.setOnClickPendingIntent(R.id.home_action,GhostWidgets.open(context,action.target))
                    row.addView(R.id.home_row,cell)
                }
                addView(R.id.home_actions,row)
            }
        }
    }

    private fun empty() {
        val detail=if(!visible)"Previews hidden" else if(!ready)"Open Uplink to sync" else when(kind.key){
            "people"->"Choose favorites"
            "drafts"->"No saved drafts"
            "followups"->"No reminders"
            "next"->"No upcoming plans"
            "lounge"->"No one in voice"
            "rewind"->"No saved moments"
            "changes"->"No new changes"
            "space","map"->"Choose a chat"
            "brief","mentions","replies"->"All caught up"
            else->"Open Uplink to sync"
        }
        if(tall)logo(w/2,h/2-37,38f)
        val mid=h/2+(if(tall)14f else 0f)
        drawText(title,w/2,mid-10,w-2*pad,if(wide)16f else 13f,fg,true,center=true)
        drawText(detail,w/2,mid+13,w-2*pad,12f,grey,center=true)
        taps.add(listOf(WidgetAction("dashboard","$title. $detail")))
    }

    private fun brief(){
        val count="${rows.size} "+if(rows.size==1)"chat" else "chats"
        val summary=rows.joinToString("  ") { "${it.name} · ${it.text}" }
        if(tall){
            header("TL;DR","spark",if(wide)"Last 24 hours" else "")
            drawText(summary,pad,92f,w-2*pad,if(wide)16f else 14f,fg,lines=if(wide)4 else 5)
            if(wide){
                rows.forEachIndexed { i,r->avatar(r,pad+14+i*21,161f,14f,false) }
                drawText("${rows.sumOf{it.count}} messages · $count",pad+35+(rows.size-1)*21,161f,181f,12f,grey)
            }else drawText(count,pad,161f,92f,12f,grey)
            dot(w-pad-16,161f,16f,purple)
            icon("arrow",w-pad-16,161f,17f,base)
        }else{
            header("TL;DR","spark",if(wide)count else "")
            drawText(if(wide)first.text else "$count to catch up",pad,57f,w-2*pad,13f,grey,lines=2)
        }
        taps.add(listOf(WidgetAction("dashboard","TL;DR. $summary")))
    }

    private fun unread(){
        val total=rows.sumOf {it.count}
        val labels=listOf("DMs","Groups","Circles")
        val icons=listOf("chat","people","circle")
        if(!tall){
            drawText(total.toString(),pad,31f,w-pad,26f,purple,true)
            drawText("Unread chats",pad,62f,130f,12f,grey)
            logo(w-pad-14,38f)
            taps.add(listOf(WidgetAction("dashboard","$total unread chats")))
            return
        }
        header(if(full)title else "Unread","")
        logo(w-pad-12,27f,24f)
        val x=if(full)76f else w/2
        val y=if(full)112f else 102f
        val box=RectF(x-47,y-47,x+47,y+47)
        paint.style=Paint.Style.STROKE
        paint.strokeWidth=8f
        paint.strokeCap=Paint.Cap.ROUND
        paint.color=0xff38383d.toInt()
        canvas.save()
        canvas.scale(fit.x, fit.y, x, y)
        if(total==0)canvas.drawOval(box,paint)
        var angle=-90f
        for((i,row) in rows.take(3).withIndex()){
            val sweep=360f*row.count/max(1,total)
            paint.color=palette[i]
            if(row.count>0)canvas.drawArc(box,angle+min(sweep/2,7f),if(row.count==total)360f else max(0.2f,sweep-14f),false,paint)
            angle+=sweep
        }
        canvas.restore()
        paint.style=Paint.Style.FILL
        drawText(total.toString(),x,y-7,78f,if(total>99)23f else 31f,fg,true,center=true)
        drawText("chats",x,y+19,70f,12f,grey,center=true)
        for((i,row)in rows.take(3).withIndex()){
            val left=if(full)169f else pad+8+i*49
            val top=if(full)74f+i*37 else 171f
            icon(icons[i],left,top,16f,palette[i])
            if(full)drawText(labels[i],left+19,top,87f,13f)
            drawText(row.count.toString(),if(full) w-48 else left+11,top,37f,12f,fg,true)
        }
        if(full){
            taps.add(listOf(dashboard))
            for((i,row)in rows.take(3).withIndex())taps.add(listOf(dashboard,WidgetAction(row.tap,"${labels[i]} ${row.count}")))
        }else taps.add(listOf(WidgetAction("dashboard","$total unread chats")))
    }

    private fun people(){
        val cols=if(wide) min(if(full)5 else 4,rows.size) else 2
        if(tall)header("Favorites","star")
        if(full)logo(w-pad-12,27f,24f)
        if(tall)taps.add(listOf(dashboard))
        val shown=rows.take(if(size==WidgetSize.SQUARE)4 else cols)
        for((index,group) in shown.chunked(cols).withIndex()){
            group.forEachIndexed { i,row->
                val x=w*(i+.5f)/group.size
                val y=when(size){WidgetSize.FULL->89f;WidgetSize.SQUARE->if(shown.size<=2)116f else 77f+index*68;else->45f}
                avatar(row,x,y,if(full)22f else 25f)
                if(full)drawText(row.name.substringBefore(" "),x,126f,w/cols-5,12f,fg,true,center=true)
            }
            taps.add(group.map{it.action()})
        }
        if(full){
            drawText("${shown.size} favorites",pad,166f,147f,12f,grey)
            icon("edit",244f,166f,16f)
            drawText("New chat",260f,166f,80f,12f,purple,true)
            taps.add(listOf(dashboard,compose))
        }
    }

    private fun networks(){
        val cols=if(tall || narrow)2 else 5
        val shown=rows.take(if(full)5 else if(tall)4 else cols)
        if(full){
            header("Networks","","${rows.sumOf{it.count}} unread")
            taps.add(listOf(dashboard))
        }
        for((line,group) in shown.chunked(cols).withIndex()){
            val actions=mutableListOf<WidgetAction>()
            group.forEachIndexed { i,row->
                if(full){
                    val x=i*w/2
                    val y=66f+line*46
                    brand(row.network,x+30,y,12f)
                    drawText(row.name,x+49,y,89f,13f,fg,true)
                    drawText(row.count.toString(),x+140,y,32f,12f,purple,true)
                }else{
                    val x=w*(i+.5f)/(if(tall)cols else group.size)
                    val y=if(tall)line*h/2+34 else 32f
                    brand(row.network,x,y,13f)
                    drawText(row.count.toString(),x,y+29,57f,13f,fg,true,center=true)
                }
                actions.add(WidgetAction(row.tap,"${row.name}, ${row.count} unread"))
            }
            if(tall && group.size==1){
                if(full)drawText("All chats",w/2+18,66f+line*46,113f,13f,grey)
                actions.add(allChats)
            }
            taps.add(actions)
        }
        if(tall)while(taps.size<(if(full)4 else 2))taps.add(listOf(dashboard))
    }

    private fun conversations() {
        val next=kind.key=="next"
        val follow=kind.key=="followups"
        val draft=kind.key=="drafts"
        val reply=kind.key=="replies"
        val chats=kind.key=="chats"
        val icon=when(kind.key){"next"->"clock";"followups"->"bookmark";"replies"->"reply";"drafts"->"edit";else->"chat"}
        val label=when(kind.key){"drafts"->"Drafts";"chats"->"Recent";else->title}
        val eta=ceil((first.at-now)/60000.0).toLong().coerceAtLeast(1)
        val until=when{eta<60->"In $eta min";eta<1440->"${eta/60}h ${eta%60}m";else->time(first.at)}
        if(!wide && (next||follow)){
            header(if(next)"Up next" else "Follow-up",icon)
            if(tall){
                drawText(if(next)until else first.text,pad,91f,w-2*pad,if(next)24f else 16f,if(next)green else fg,true,if(next)1 else 3)
                drawText(time(first.at),pad,133f,w-2*pad,12f,grey)
                drawText(first.name,pad,163f,w-2*pad,13f,fg,true)
            }else drawText(if(next)until else time(first.at),pad,59f,w-2*pad,15f,green)
            return
        }
        if(narrow){
            header(when{draft->"${rows.size} drafts";reply->"${rows.size} to reply";else->label},icon)
            if(draft) drawText("Continue writing",pad,59f,w-2*pad,12f,grey)
            else rows.take(3).forEachIndexed{i,r->avatar(r,pad+14+i*23,60f,14f,false)}
            return
        }
        val shown=rows.take(if(!tall)1 else if(chats)3 else 2)
        val start=if(tall)38f else 0f
        if(tall){
            header(if(full && chats)title else label,if(chats)"" else icon)
            if(chats)icon("edit",w-28,25f,17f)
            taps.add(if(chats)listOf(dashboard,dashboard,compose)else listOf(dashboard))
        }
        val step=(h-start)/shown.size
        // One header band, then equal-height slots matching the visible item rows.
        val bands=if(tall && shown.size<3)4/shown.size else 1
        for((i,row) in shown.withIndex()){
            val y=start+step*(i+.5f)
            val radius=if(wide)if(chats&&tall)17f else 20f else 15f
            if(follow || next){
                dot(pad+radius,y,radius,0xff32313f.toInt())
                icon(icon,pad+radius,y,17f,if(next)green else purple)
            }else avatar(row,pad+radius,y,radius)
            val left=pad+radius*2+11
            if(!wide){
                drawText(row.name,left,y,w-left-20,13f,fg,true)
                if(chats && row.count>0)dot(w-14,y,3f,purple)
            }else{
                val right=w-pad-(if(reply)42 else 0)
                drawText(row.name,left,y-10,right-left-75,14f,fg,true)
                val detail=when{draft && !tall->"Draft";next && i==0->until;else->time(row.at)}
                drawText(detail,right-68,y-10,71f,11.5f,when{next->green;follow||draft->amber;else->grey})
                drawText(row.text,left,y+10,right-left-10,13f,grey)
                if(reply){
                    dot(w-pad-16,y,16f,0xff323141.toInt())
                    icon("reply",w-pad-16,y,16f)
                }
                if(chats&&row.count>0)dot(right-5,y+10,3.5f,purple)
            }
            repeat(bands){taps.add(listOf(row.action()))}
        }
    }

    private fun mention() {
        if(narrow){
            header("Mention","at")
            drawText(first.name,pad,58f,w-2*pad,13f,grey)
        }else if(tall){
            header("Mentions","at",if(full)time(first.at) else "")
            if(full)avatar(first,38f,74f)
            val left=if(full)70f else pad
            drawText(first.optString("who").ifBlank {first.name},left,63f,w-left-pad,14f,fg,true)
            drawText(first.name,left,84f,w-left-pad,12f,grey)
            drawText(first.text,pad,122f,w-2*pad,14f,fg,lines=2)
            icon("wave",pad+12,165f,23f)
            drawText("${first.optInt("depth")} since",pad+34,165f,w-pad-45,12f,grey)
            if(wide)icon("arrow",w-30,165f)
        }else{
            dot(38f,45f,21f,0xff343244.toInt())
            icon("at",38f,45f)
            drawText(first.name,72f,32f,186f,15f,fg,true)
            drawText(time(first.at),268f,32f,69f,11f,grey)
            drawText(first.text,72f,58f,260f,13f,grey)
        }
    }

    private fun space() {
        val y=if(tall)40f else 45f
        if(narrow){
            icon("rocket",28f,26f)
            drawText(first.name,pad,61f,w-2*pad,14f,fg,true)
        }else{
            if(wide){
                box(pad,y-21,42f,42f,14f,0xff323141.toInt())
                icon("rocket",pad+21,y,22f)
            }
            val left=if(wide)72f else pad
            drawText(first.name,left,y-11,w-left-64,15f,fg,true)
            drawText(first.text,left,y+11,w-left-64,12f,grey)
        }
        if(first.count>0){
            box(w-53,if(narrow)14f else y-16,38f,23f,12f,purple)
            drawText(first.count.toString(),w-34,if(narrow)25f else y-5,35f,12f,base,true,center=true)
            if(!narrow)icon("wave",w-34,y+16,24f)
        }
        if(tall){
            box(pad,81f,w-2*pad,1f,0f,0x16ffffff)
            for((i,line)in first.rows("lines").take(2).withIndex()){
                val top=111f+42*i
                if(wide)avatar(line,32f,top,13f)
                val left=if(wide)54f else pad
                drawText("${line.name}  ${line.text}",left,top,w-left-pad,13f,grey,lines=2)
            }
        }
    }

    private fun lounge() {
        val members=first.strings("members")
        val room=first.name.substringAfterLast(" · ")
        val count="${first.count} in voice"
        if(tall||narrow){
            header(room,"headphones","",green)
            if(full){
                val signal=listOf(4,12,8,17,24,12,6,13,21,8,11,14,8,3)
                for((i,v)in signal.withIndex())box(w-90f+i*5,27f-v/2f,3f,v.toFloat(),2f,green)
            }
            val group=first.name.substringBeforeLast(" · ","")
            drawText(if(full && group.isNotBlank())"$group · $count" else count,pad,59f,w-2*pad,13f,grey)
        }else{
            drawText(room,111f,34f,113f,15f,fg,true)
            drawText(count,111f,57f,113f,12f,grey)
        }
        if(narrow)return
        for((i,name)in members.take(3).withIndex()){
            val x=if(full)42f+i*65 else 31f+i*(if(tall)38 else 23)
            val y=if(tall)112f else 45f
            avatar(JSONObject().put("name",name),x,y,if(full)22f else 15f)
            if(full)drawText(name.substringBefore(' '),x,154f,61f,12f,fg,center=true)
        }
        val x=if(wide)243f else 41f
        val y=if(full)123f else if(wide)45f else 159f
        box(x,y-19,87f,38f,19f,green)
        icon("mic",x+22,y,15f,base)
        drawText("Join",x+37,y,46f,14f,base,true)
        taps.add(listOf(WidgetAction(first.tap,"Join $room. $count")))
    }

    private fun rewind(){
        val offset=first.optInt("offset")
        val duration=max(1,first.optInt("seconds"))
        fun clock(n:Int)="%d:%02d".format(n/60,n%60)
        if(narrow){
            dot(33f,45f,17f,purple);icon("play",33f,45f,16f,base)
            drawText("Resume",61f,34f,92f,14f,fg,true)
            drawText(clock(offset),61f,57f,92f,12f,grey)
            return
        }
        val left=if(tall)pad else 72f
        drawText(title,left,24f,152f,15f,fg,true)
        if(wide)drawText(if(tall)first.name else clock(offset),223f,24f,107f,12f,grey)
        if(tall){
            drawText(first.optString("who"),pad,59f,w-2*pad,12f,grey)
            drawText(first.text,pad,93f,w-2*pad,if(full)17f else 14f,fg,true,2)
        }else drawText(first.text,left,46f,w-left-pad,13f,grey)
        val y=if(tall)149f else 45f
        dot(37f,y,19f,purple);icon("play",37f,y,18f,base)
        val levels=first.optJSONArray("levels")?:return
        val step=(w-86)/max(1,levels.length())
        for(i in 0 until levels.length()){
            val size=3f+min(15,levels.optInt(i)*5)
            box(69+i*step,(if(tall)y-6 else 67f)-size/2,step*.55f,size,2f,if(i*duration<=offset*levels.length())purple else 0xff656570.toInt())
        }
        if(tall){
            drawText(clock(offset),69f,y+17,44f,11f,purple)
            drawText(clock(duration),w-54,y+17,45f,11f,grey)
        }
    }

    private fun change() {
        val old=first.optString("before")
        if(!narrow)header("Plan changed","refresh",if(wide)time(first.at)else "",amber)
        val y=if(tall)90f else if(wide)58f else 25f
        if(narrow){
            drawText(first.name,pad,y,w-2*pad,14f,fg,true)
            drawText(first.text,pad,59f,w-2*pad,13f,amber,true,2)
            return
        }
        if(tall)drawText(first.name,pad,57f,w-2*pad,14f,fg,true)
        if(wide){
            drawText(old,pad,y+8,129f,14f,grey,lines=2)
            icon("arrow",163f,y+8,17f,grey)
            drawText(first.text,183f,y+8,152f,15f,amber,true,2)
        }else{
            drawText(old,pad,86f,w-2*pad,12f,grey)
            drawText(first.text,pad,123f,w-2*pad,14f,amber,true,2)
        }
        if(tall)drawText(first.optString("who"),pad,162f,w-2*pad,12f,grey)
    }

    private fun chatMap() {
        val bars=first.optJSONArray("bars") ?: return
        val n=bars.length().coerceAtLeast(1)
        val unread=first.count.coerceAtMost(n)
        val footer="${first.count} new"
        if(wide)header(first.name,"map",footer)
        else{
            icon("map",26f,24f)
            drawText(first.name,pad,h/2,w-71,if(tall)16f else 12f,fg,true,2)
            drawText(footer,pad,h-19,w-62,12f,purple,true)
            canvas.save()
            canvas.translate(w-18,0f)
            canvas.rotate(90f)
        }
        val length=(if(wide)w else h)-2*pad
        val baseLine=if(wide)if(tall)88f else 69f else 30f
        val step=(length-7)/n
        for(i in 0 until n){
            val bar=bars.optJSONArray(i)?:continue
            val height=5f+sqrt(bar.optInt(0).toFloat())*1.9f
            val read=i<n-unread
            val color=palette[bar.optInt(1).coerceIn(0,3)]
            box(pad+i*step+(if(read)0 else 7),baseLine-height,(step*.75f).coerceIn(.7f,12f),height,2f,
                if(read)(color and 0xffffff) or 0x66000000 else color)
        }
        if(unread>0)box(pad+(n-unread)*step+2,baseLine-32,1.4f,34f,1f,fg)
        if(!wide)canvas.restore()
        if(full){
            drawText(time(first.optLong("from")),pad,102f,106f,11f,grey)
            drawText(time(first.at),w-85,102f,73f,11f,grey)
            icon("spark",pad+9,145f,16f)
            drawText(first.optString("summary"),pad+27,148f,w-2*pad-27,14f,fg,lines=3)
        }
    }
}
