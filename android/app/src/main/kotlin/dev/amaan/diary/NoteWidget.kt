package dev.amaan.diary

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * The pencil: one tap writes a quick diary note. It opens [QuickNoteActivity], a card over the
 * home screen; the note goes into the diary without Me opening. The amber circle is the diary's
 * own write button.
 *
 * (In AMN this was a Glance widget in amn_widgets; here a plain layout does the same.)
 */
class NoteWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, QuickNoteActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val views = RemoteViews(context.packageName, R.layout.note_widget).apply {
            setOnClickPendingIntent(R.id.note_widget, open)
        }
        manager.updateAppWidget(ids, views)
    }
}
