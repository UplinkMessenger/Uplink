package com.infamousvague.ghostmessaging

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/** The loaded native core matches the ABI contract read from native/core/src/contract.rs at build time. */
class CoreContractTest {
    @Test fun loadedCoreMatchesBuildContract() {
        val loaded = Core.contract().toUInt()
        assertNotEquals(0u, loaded)
        assertEquals(BuildConfig.CORE_CONTRACT.toUInt(), loaded)
    }
}
