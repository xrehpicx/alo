package com.yapdictate.android.core

import com.yapdictate.android.ghost.GhostFile
import com.yapdictate.android.ghost.GhostState
import com.yapdictate.android.ime.LetterLayout
import com.yapdictate.android.ime.YapKeyReachability
import com.yapdictate.android.ime.YapWords
import com.yapdictate.android.speech.Speakers
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.InputStream
import java.io.RandomAccessFile
import javax.crypto.spec.SecretKeySpec

/** Files that are far longer than anything alo writes. */
class BoundedFilesTest {
    @get:Rule val folder = TemporaryFolder()
    private fun file(name: String) = File(folder.root, name)
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }

    /** Longer than an array can be, so reading all of it can only fail. It takes no room on the disk. */
    private fun File.makeHuge() = apply { parentFile!!.mkdirs(); RandomAccessFile(this, "rw").use { it.setLength(3L * 1024 * 1024 * 1024) } }
    /** Still means what it did, and is over [bytes]: only how long it is speaks against it. */
    private fun File.padTo(bytes: Int) = apply { appendBytes(ByteArray(bytes + 1 - length().toInt()) { ' '.code.toByte() }) }
    private fun asides(name: String) = asidesOf(file(name))

    @After fun tidy() {
        YapKeyReachability.open(null, LetterLayout.QWERTY)
        YapKeyReachability.reset()
    }

    // ---------- reading ----------

    @Test fun aFileMayBeAsLongAsItMayBeAndNoLonger() {
        for (size in listOf(0, 1, 9_999, 10_000)) {
            val bytes = ByteArray(size) { it.toByte() }
            file("a").writeBytes(bytes)
            assertArrayEquals(bytes, readBytesBounded(file("a"), 10_000))
        }
        file("a").writeBytes(ByteArray(10_001))
        assertThrows(FileTooLargeException::class.java) { readBytesBounded(file("a"), 10_000) }
        assertThrows(FileTooLargeException::class.java) { readTextBounded(file("a").makeHuge(), 10_000) }
        file("a").delete()
        file("a").writeText("žluťoučký 🐎")
        assertEquals("žluťoučký 🐎", readTextBounded(file("a"), 100))
    }

    /** It never says how much there is, and there's always more. */
    private class Endless : InputStream() {
        var taken = 0L
        var most = 0
        override fun read(): Int { taken++; return 1 }
        override fun read(b: ByteArray, off: Int, len: Int): Int { most = maxOf(most, b.size); taken += len; return len }
    }

    @Test fun whatComesOutCountsNotWhatWasSaid() {
        for (expected in listOf(0, 10, 200_000, Int.MAX_VALUE)) {
            val from = Endless()
            assertNull(from.readAtMost(200_000, expected))
            assertEquals(200_001, from.taken)
            assertTrue("a buffer of ${from.most}", from.most <= 200_000)
        }
        val bytes = ByteArray(200_000) { it.toByte() }
        for (expected in listOf(0, 10, 199_999, 200_000, 300_000)) assertArrayEquals(bytes, bytes.inputStream().readAtMost(200_000, expected))
    }

    /** A file whose length is said to be 0, and that never ends. */
    @Test fun aFileThatDoesntKnowItsLengthIsHeldToItToo() {
        val zero = File("/dev/zero")
        org.junit.Assume.assumeTrue(zero.exists() && zero.length() == 0L)
        assertThrows(FileTooLargeException::class.java) { readBytesBounded(zero, 100_000) }
    }

    @Test fun nothingIsWrittenThatCouldntBeReadAgain() {
        assertTrue(writeBytesBounded(file("deep/a"), ByteArray(10), 10))
        assertThrows(FileTooLargeException::class.java) { writeBytesBounded(file("deep/a"), ByteArray(11), 10) }
        assertEquals(10L, file("deep/a").length())
    }

    /** What's in the app itself is as long as it is; everything else has a limit. */
    @Test fun nothingReadsAWholeFileUnasked() {
        val unbounded = Regex("""\.(readText|readBytes|readLines|readAllBytes|forEachLine|useLines)\(""")
        val found = File("src/main/java").walk().filter { it.extension == "kt" }
            .flatMap { f -> f.readLines().filter { unbounded.containsMatchIn(it) }.map { f.name to it.trim() } }.toList()
        assertTrue("$found", found.isNotEmpty())
        assertEquals(emptyList<Pair<String, String>>(), found.filterNot { (name, line) -> "assets.open(" in line || name == "AboutScreen.kt" })
    }

    // ---------- Privacy Lock and Ghost Mode ----------

    @Test fun settingsThatAreTooLongCountAsLocked() {
        YapRepository(folder.root).apply {
            updateSettings { it.copy(ownerName = "Kim") }
            addDictation("mine", "mine", YapDictationSource.APP)
        }
        YapRepository(folder.root)
        // It still says that it's unlocked.
        file("settings.json").padTo(4 * 1024 * 1024)
        val repo = YapRepository(folder.root)
        assertTrue(repo.isPrivacyLocked() && repo.lockedItself.value)
        assertNull(repo.openCapture())
        assertTrue(repo.history.value.isEmpty())
        assertEquals("Kim", repo.settings.value.ownerName)
        // Until you say otherwise.
        assertTrue(YapRepository(folder.root).isPrivacyLocked())
        YapRepository(folder.root).updateSettings { it.copy(privacyLockEnabled = false) }
        assertEquals(listOf("mine"), YapRepository(folder.root).history.value.map { it.formattedText })
    }

    @Test fun soDoSettingsNothingCanBeReadOf() {
        file("settings.json").makeHuge()
        file("settings.last.json").makeHuge()
        val repo = YapRepository(folder.root)
        assertTrue(repo.isPrivacyLocked() && repo.lockedItself.value)
        assertNull(repo.openCapture())
    }

    @Test fun ghostModeThatCantBeReadIsTakenForOn() {
        val ghost = GhostFile(file("ghost.json"))
        assertNull("never on", ghost.read())
        ghost.save(GhostState(false))
        assertEquals(GhostState(false), ghost.read())
        file("ghost.json").padTo(GhostFile.MAX_BYTES)
        assertEquals(GhostState(active = true, expiresAt = null), ghost.read())
        file("ghost.json").makeHuge()
        assertTrue(ghost.read()!!.isOn(Long.MAX_VALUE))
        file("ghost.json").delete()
        file("ghost.json").writeText("{\"active\":fal")
        assertTrue(ghost.read()!!.active)
        ghost.save(GhostState(false))
        assertFalse(ghost.read()!!.active)
    }

    // ---------- everything else ----------

    private val stores = listOf("history.json", "turns.json", "turns.mac.json", "clipboard.json", "bookmarks.json", "days.json", "forgotten.json")

    @Test fun whatYouSaidIsSetAsideAndAloGoesOn() {
        for (name in stores) file(name).makeHuge()
        file("sync.json").makeHuge()
        val repo = YapRepository(folder.root)
        repo.flushTurns()
        assertFalse(repo.isPrivacyLocked())
        assertTrue(repo.history.value.isEmpty() && repo.turns.value.isEmpty() && repo.clipboardHistory.value.isEmpty())
        assertFalse(repo.syncState.value.isPaired)
        assertFalse("a pairing is never written over", repo.savePairing { it.copy(token = "t") })

        repo.addDictation("new", "new", YapDictationSource.APP)
        repo.addTurn("heard")
        repo.addBookmark("marked")
        repo.flushTurns()
        val later = YapRepository(folder.root)
        later.flushTurns()
        assertEquals(listOf("new"), later.history.value.map { it.formattedText })
        assertEquals(listOf("heard"), later.turns.value.map { it.text })
        for (name in stores) assertEquals(name, 3L * 1024 * 1024 * 1024, asides(name).single().length())

        // Forgetting what was there forgets that too.
        later.clearHistory()
        later.clearTimeline()
        later.clearClipboard()
        for (name in stores - "forgotten.json") assertEquals(name, emptyList<File>(), asides(name))
    }

    @Test fun talkThatIsTooLongLosesItsOldestLines() {
        val repo = YapRepository(folder.root)
        for (i in 1L..5L) repo.addTurn("$i" + "x".repeat(4 * 1024 * 1024), timestampMillis = i, tags = emptyList())
        repo.flushTurns()
        val later = YapRepository(folder.root)
        assertTrue(later.turns.value.isNotEmpty() && later.turns.value.size < 5)
        assertEquals('5', later.turns.value.last().text.first())
    }

    @Test fun sealedFilesThatAreTooLongAreUnreadable() {
        val sealed = file("a.sealed")
        vault.write(sealed, ByteArray(1_000))
        assertEquals(1_000, vault.read(sealed)!!.size)
        assertThrows(FileTooLargeException::class.java) { vault.write(sealed, ByteArray(Vault.MAX_BYTES)) }
        assertEquals("the old one stays", 1_000, vault.read(sealed)!!.size)
        sealed.makeHuge()
        assertThrows(Vault.Unreadable::class.java) { vault.read(sealed) }
    }

    @Test fun notesThatAreTooLongStayWhereTheyAre() = runBlocking {
        for (name in listOf("notes.json", "notes.sealed")) {
            val huge = file(name).makeHuge()
            val notes = YapNotes(folder.root, this, vault) { false }
            assertTrue(notes.notes.value.isEmpty())
            notes.put(YapNote(text = "new"))
            notes.flush()
            assertEquals(name, 3L * 1024 * 1024 * 1024, huge.length())
            assertTrue(huge.delete())
        }
    }

    @Test fun peopleWhoseFileIsTooLongAreSetAside() {
        file("people.sealed").makeHuge()
        val people = YapPeople(folder.root, vault, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined)
        assertTrue(people.people.value.isEmpty())
        people.add("Raj")
        assertEquals(1, asides("people.sealed").size)
        assertEquals(1, YapPeople(folder.root, vault, CoroutineScope(Dispatchers.Unconfined)).people.value.size)
    }

    @Test fun voicesThatAreTooLongAreSetAside() {
        val kim = """{"voices":[{"id":"a","name":"Kim","embedding":[1.0,0.0],"samples":1}]}"""
        fun open() = Speakers(log = {}).apply { open(file("voices.json")) }
        file("voices.json").writeText(kim)
        assertEquals("Kim", open().profiles.value.single().name)
        file("voices.json").padTo(4 * 1024 * 1024)
        val speakers = open()
        assertTrue(speakers.profiles.value.isEmpty())
        assertEquals(1, asides("voices.json").size)
        // A voice that's forgotten isn't in there either.
        speakers.forget("a")
        assertEquals(0, asides("voices.json").size)
    }

    @Test fun reachThatIsTooLongStartsOver() {
        val name = "key_reachability.json"
        file(name).writeText("""{"stats":{"t":{"hits":7}},"displayWeights":{"t":1.2}}""")
        YapKeyReachability.open(folder.root, LetterLayout.QWERTY)
        assertEquals(7, YapKeyReachability.totalObservations())
        file(name).padTo(512 * 1024)
        YapKeyReachability.open(folder.root, LetterLayout.QWERTY)
        assertEquals(0, YapKeyReachability.totalObservations())
        assertTrue(YapKeyReachability.displayWeights.value.values.all { it == 1f })
        assertEquals(1, asides(name).size)
    }

    @Test fun learnedWordsThatAreTooManyAreSetAside() {
        val learned = file("keyboard_learned.json")
        learned.writeText("""{"unigrams":{"zorblatone":5}}""")
        YapWords.loadUser(learned)
        assertTrue(YapWords.isWord("zorblatone"))
        learned.writeText("""{"unigrams":{"zorblattwo":5}}""")
        learned.padTo(YapWords.MAX_USER_BYTES)
        YapWords.loadUser(learned)
        assertFalse(YapWords.isWord("zorblattwo"))
        assertEquals(1, asides(learned.name).size)
    }

    /** Your notes don't hold up the start of alo, nor does Privacy Lock wait for anything. */
    @Test fun notesAreReadInTheBackground() {
        val source = File("src/main/java/com/yapdictate/android/YapApplication.kt").readText()
        assertTrue("val notes by lazy { YapNotes(this, scope) }" in source)
        val start = source.substringAfter("override fun onCreate()")
        assertTrue("scope.launch(Dispatchers.IO) { notes }" in start)
        assertTrue(start.trimStart().removePrefix("{").trimStart().startsWith("super.onCreate()\n        repository = YapRepository(this)"))
    }
}
