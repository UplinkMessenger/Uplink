package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text

/** Android passes the full carrier result before scheduling a retry or marking the message sent. */
object MmsWhy {
    const val TRIES = 3
    data class Outcome(val sent: Boolean, val reason: String, val wait: Long, val smaller: Boolean)
    data class Fetch(val address: String, val host: String, val askWithId: Boolean, val gone: Boolean)

    fun outcome(code: Int, http: Int, status: Int?, words: String?, tries: Int) =
        Core.ask("mms_outcome") {
            u32(code)
            u32(http)
            optional(status) { u8(it) }
            text(words.orEmpty())
            u32(tries)
        }.run { Outcome(flag(),text(),long,flag()) }

    fun next(inOutbox: Boolean, tries: Int) = Core.ask("mms_next_try") {
        flag(inOutbox)
        u32(tries)
    }.optional { int }

    private fun reason(code: Int, http: Int, download: Boolean) = Core.ask("mms_reason") {
        u32(code)
        u32(http)
        flag(download)
    }.text()

    fun send(code: Int, http: Int = 0) = reason(code,http,false)
    fun download(code: Int, http: Int = 0) = reason(code,http,true)
    fun worthAnotherTry(code: Int, http: Int) = outcome(code,http,null,null,1).wait > 0
    fun waitBefore(next: Int) = outcome(3,0,null,null,next - 1).wait

    fun fetch(location: String, transactionId: String?, append: Boolean, http: Int) =
        Core.ask("mms_fetch") {
            text(location)
            text(transactionId.orEmpty())
            flag(append)
            u32(http)
        }.run { Fetch(text(),text(),flag(),flag()) }
    fun fetchAddress(location: String, transactionId: String?, append: Boolean) = fetch(location,transactionId,append,0).address
    fun worthAskingWithId(http: Int, location: String?, transactionId: String?, wentWithId: Boolean) =
        fetch(location.orEmpty(),transactionId,wentWithId,http).askWithId
    fun hostOf(location: String) = fetch(location,null,false,0).host
    fun refused(status: Int?, text: String?) = Core.ask("mms_refusal") {
        optional(status) { u8(it) }
        text(text.orEmpty())
    }.optional { text() }
}
