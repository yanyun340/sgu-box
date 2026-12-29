package edu.sgu.sgu_box

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdatePackageTest {
    private val installed = UpdatePackage("edu.sgu.sgu_box", "2.1.1", 2034, setOf("release"))
    private val next = installed.copy(version = "2.2.0", code = 2035)

    @Test fun requiresNewerCodeAndAdvertisedVersionOfInstalledApp() {
        assertTrue(next.matchesUpdateOf(installed, "2.2.0"))
        assertFalse(next.matchesUpdateOf(installed, "2.3.0"))
        assertFalse(next.copy(name = "other").matchesUpdateOf(installed, "2.2.0"))
        assertFalse(next.copy(code = 2034).matchesUpdateOf(installed, "2.2.0"))
        assertFalse(next.copy(code = 2033).matchesUpdateOf(installed, "2.2.0"))
    }

    @Test fun requiresIdenticalNonEmptySignerSets() {
        for (signers in listOf(setOf("debug"), setOf("release", "extra"), emptySet())) {
            assertFalse(next.copy(signers = signers).matchesUpdateOf(installed, "2.2.0"))
        }
        assertFalse(next.copy(signers = emptySet())
            .matchesUpdateOf(installed.copy(signers = emptySet()), "2.2.0"))
    }
}
