package com.infamousvague.ghostmessaging

import java.io.File
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the release build's shrinker is to leave in place (proguard-rules.pro). */
class ShrinkerRulesTest {
    @Test fun mlKitsPartsKeepTheConstructorsTheyAreMadeBy() {
        val rules = File("proguard-rules.pro").readText()
        val kept = Regex("""(?m)^-keep class \* implements com\.google\.firebase\.components\.ComponentRegistrar \{ void <init>\(\); \}$""")
        assertTrue(kept.containsMatchIn(rules))
    }
}
