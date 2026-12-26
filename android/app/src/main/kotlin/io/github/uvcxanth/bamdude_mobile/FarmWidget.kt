package io.github.uvcxanth.bamdude_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

class FarmWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val views = RemoteViews(context.packageName, R.layout.farm_widget)
        views.setTextViewText(R.id.summary, widgetData.getString("summary", context.getString(R.string.widget_open)))
        val intent = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        views.setOnClickPendingIntent(R.id.farm, PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE))
        appWidgetManager.updateAppWidget(appWidgetIds, views)
    }
}
