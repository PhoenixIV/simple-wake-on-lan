package com.henrikherzig.simplewol

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetBackgroundIntent
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray

/** Lists the saved devices; tapping a row sends its wake packets from Dart. */
class DeviceListWidget : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context))
        }
    }

    private fun buildViews(context: Context): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.device_list_widget)
        val data = HomeWidgetPlugin.getData(context)

        val devices = try {
            JSONArray(data.getString("devices", "[]"))
        } catch (e: Exception) {
            JSONArray()
        }

        val status = when (data.getString("statusKind", null)) {
            "waking" -> context.getString(R.string.widget_waking, data.getString("statusName", ""))
            "sent" -> context.getString(R.string.widget_sent, data.getString("statusName", ""))
            "failed" -> context.getString(R.string.widget_failed)
            else -> null
        }
        if (status == null) {
            views.setViewVisibility(R.id.widget_status, View.GONE)
        } else {
            views.setTextViewText(R.id.widget_status, status)
            views.setViewVisibility(R.id.widget_status, View.VISIBLE)
        }
        views.setViewVisibility(
            R.id.widget_empty,
            if (devices.length() == 0) View.VISIBLE else View.GONE
        )
        views.setOnClickPendingIntent(
            R.id.widget_empty,
            HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
        )

        val rows = intArrayOf(
            R.id.row_0, R.id.row_1, R.id.row_2, R.id.row_3,
            R.id.row_4, R.id.row_5, R.id.row_6, R.id.row_7
        )
        val names = intArrayOf(
            R.id.row_0_name, R.id.row_1_name, R.id.row_2_name, R.id.row_3_name,
            R.id.row_4_name, R.id.row_5_name, R.id.row_6_name, R.id.row_7_name
        )
        for (i in rows.indices) {
            val device = devices.optJSONObject(i)
            if (device == null) {
                views.setViewVisibility(rows[i], View.GONE)
                continue
            }
            views.setViewVisibility(rows[i], View.VISIBLE)
            views.setTextViewText(names[i], device.optString("name"))
            val uri = Uri.parse("swol://wake").buildUpon()
                .appendQueryParameter("id", device.optString("id"))
                .build()
            views.setOnClickPendingIntent(
                rows[i],
                HomeWidgetBackgroundIntent.getBroadcast(context, uri)
            )
        }
        return views
    }
}
