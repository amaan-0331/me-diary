package dev.amaan.diary

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * "Me" in Android's share sheet, for text: an assistant's list of people, or the people
 * someone in the family sent. It keeps the text for the diary (Handoff.keep) and brings Me
 * forward the way its icon would, so the diary that's already open takes it, instead of a
 * second Me starting inside the other app.
 */
class ShareInActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = intent?.takeIf { it.action == Intent.ACTION_SEND }?.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        if (!text.isNullOrBlank()) Handoff.keep(this, text)
        startActivity(
            Intent(this, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED),
        )
        finish()
    }
}
