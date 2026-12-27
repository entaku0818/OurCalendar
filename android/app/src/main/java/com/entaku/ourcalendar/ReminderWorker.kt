package com.entaku.ourcalendar

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.time.ZonedDateTime
import java.time.Duration
import java.util.concurrent.TimeUnit

internal fun Context.canNotify() = Build.VERSION.SDK_INT < 33 ||
    checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

class ReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = with(applicationContext) {
        if (!allowed() || !canNotify()) return Result.success()
        try {
            val state = CalendarRepository(this).read()
            val manager = getSystemService(NotificationManager::class.java)
            if (state.notify && state.rows.any { it.status.pending } && !isStopped) {
                manager.createNotificationChannel(NotificationChannel(NAME, "共有の確認", NotificationManager.IMPORTANCE_DEFAULT))
                val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                manager.notify(1, Notification.Builder(this, NAME)
                    .setContentTitle("予定の共有を確認しましょう")
                    .setContentText("未仕分けまたは変更のある予定があります")
                    .setSmallIcon(android.R.drawable.ic_menu_my_calendar)
                    .setContentIntent(open).setAutoCancel(true).build())
            } else manager.cancel(1)
            Result.success()
        } catch (_: Exception) {
            Result.retry()
        }
    }

    companion object {
        private const val NAME = "share-reminder"
        fun schedule(context: Context, enabled: Boolean) {
            val work = WorkManager.getInstance(context)
            if (!enabled) {
                work.cancelUniqueWork(NAME)
                context.getSystemService(NotificationManager::class.java).cancel(1)
                return
            }
            val now = ZonedDateTime.now()
            val nine = now.withHour(9).withMinute(0).withSecond(0)
            val next = if (nine.isAfter(now)) nine else nine.plusDays(1)
            val request = PeriodicWorkRequest.Builder(ReminderWorker::class.java, 24, TimeUnit.HOURS)
                .setInitialDelay(Duration.between(now, next).toMillis(), TimeUnit.MILLISECONDS).build()
            work.enqueueUniquePeriodicWork(NAME, ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}
