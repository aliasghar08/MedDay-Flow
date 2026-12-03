package com.dartnexuslab.meddayflow

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * Android Home Screen Widget displaying the next due medication dose and daily adherence.
 */
class MedDayWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        const val KEY_DUE_NEXT_NAME = "widget_due_next_name"
        const val KEY_DUE_NEXT_DOSAGE = "widget_due_next_dosage"
        const val KEY_DUE_NEXT_TIME = "widget_due_next_time"
        const val KEY_TAKEN_COUNT = "widget_taken_count"
        const val KEY_TOTAL_COUNT = "widget_total_count"
        const val KEY_MASK_NAMES = "widget_mask_med_names"

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, MedDayWidgetProvider::class.java)
            )
            for (id in ids) {
                updateWidget(context, manager, id)
            }
        }

        private fun updateWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(
                AlarmReceiver.PREFS_NAME,
                Context.MODE_PRIVATE
            )
            val maskNames = prefs.getBoolean(KEY_MASK_NAMES, false)
            val rawName = prefs.getString(KEY_DUE_NEXT_NAME, null)
            val dosage = prefs.getString(KEY_DUE_NEXT_DOSAGE, "") ?: ""
            val time = prefs.getString(KEY_DUE_NEXT_TIME, "") ?: ""
            val taken = prefs.getInt(KEY_TAKEN_COUNT, 0)
            val total = prefs.getInt(KEY_TOTAL_COUNT, 0)

            val displayName = when {
                rawName.isNullOrBlank() -> "All Caught Up"
                maskNames -> "Scheduled Medication"
                else -> rawName
            }
            val detail = when {
                rawName.isNullOrBlank() -> "No pending doses"
                maskNames -> if (time.isNotEmpty()) "Due at $time" else "Check app for details"
                else -> listOf(dosage, time).filter { it.isNotEmpty() }.joinToString(" • ")
            }

            val views = RemoteViews(context.packageName, R.layout.medday_widget_layout)
            views.setTextViewText(R.id.widget_med_name, displayName)
            views.setTextViewText(R.id.widget_med_detail, detail)
            views.setTextViewText(R.id.widget_adherence, "Today: $taken/$total taken")

            val launchIntent = Intent(context, MainActivity::class.java)
            val pendingIntent = PendingIntent.getActivity(
                context,
                0,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
