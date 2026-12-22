package com.infamousvague.ghostmessaging

import java.util.concurrent.Executor

/** The thread each of Dart's calls is answered on (MainActivity.handleCalls' `bg`): all of them [io]'s, one after another in the order they were asked. */
internal class Lanes(private val io: Executor) {
    /** Answers [method] with [work]; [thread] is the conversation it names, where it names one. */
    fun run(method: String, thread: Long?, work: Runnable) = io.execute(work)
}
