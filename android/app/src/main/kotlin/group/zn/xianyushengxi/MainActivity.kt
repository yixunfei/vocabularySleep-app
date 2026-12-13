package group.zn.xianyushengxi

import android.Manifest
import android.app.ActivityManager
import android.app.AlarmManager
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.app.WallpaperManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.provider.CalendarContract
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale
import java.util.TimeZone

class MainActivity : FlutterFragmentActivity() {
    private val lexiconPackagePicker by lazy { LexiconPackageDirectoryPicker(this) }
    private val reminderChannelName = "vocabulary_sleep/reminder"
    private val systemSpeechChannelName = "vocabulary_sleep/system_speech"
    private val systemCalendarChannelName = "vocabulary_sleep/system_calendar"
    private val todoReminderChannelName = "vocabulary_sleep/todo_reminder"
    private val fakeCallChannelName = "vocabulary_sleep/fake_call"
    private val systemAudioChannelName = "vocabulary_sleep/system_audio"
    private val lifeDisplayChannelName = "vocabulary_sleep/life_display"
    private val lifeDeviceChannelName = "vocabulary_sleep/life_device"

    private val reminderHandler = Handler(Looper.getMainLooper())
    private val speechHandler = Handler(Looper.getMainLooper())

    private var reminderRingtone: Ringtone? = null
    private var reminderVibrator: Vibrator? = null
    private var stopReminderRunnable: Runnable? = null
    private var reminderTts: TextToSpeech? = null
    private var reminderTtsReady = false
    private var pendingAnnouncementText: String? = null
    private var pendingAnnouncementLanguageTag: String? = null

    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingSpeechStartResult: MethodChannel.Result? = null
    private var pendingSpeechStopResult: MethodChannel.Result? = null
    private var pendingSpeechLanguageTag: String? = null
    private var speechStopTimeoutRunnable: Runnable? = null
    private var speechTranscript: String = ""
    private var speechLocale: String? = null
    private var speechErrorCode: String? = null
    private var speechListening = false
    private var speechFinalized = false
    private var speechUsingIntentActivity = false
    private var ignoreNextSpeechIntentResult = false
    private var activeSpeechSessionToken: Long? = null
    private var nextSpeechSessionToken = 0L
    private var lifeLightLux: Float? = null
    private var lifeLightTimestampMillis: Long? = null
    private var lifeLightSensorName: String? = null
    private var lifeLightSensorListener: SensorEventListener? = null

    private var pendingCalendarResult: MethodChannel.Result? = null
    private var pendingCalendarMethod: String? = null
    private var pendingCalendarArguments: Map<*, *>? = null
    private var pendingTodoReminderPermissionResult: MethodChannel.Result? = null
    private var pendingTodoLaunchId: Int? = null
    private var pendingTodoActionType: String? = null
    private var pendingTodoSnoozeMinutes: Int = 10

    private data class CalendarReminderSpec(
        val minutes: Int,
        val method: Int,
    )

    companion object {
        private const val speechPermissionRequestCode = 44102
        private const val calendarPermissionRequestCode = 44103
        private const val speechIntentRequestCode = 44104
        private const val todoNotificationPermissionRequestCode = 44105
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        capturePendingTodoLaunch(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        lexiconPackagePicker.register(flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            reminderChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "playReminder" -> {
                    result.success(playReminder(call.arguments as? Map<*, *>))
                }

                "stopReminder" -> {
                    stopReminder()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            systemSpeechChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> {
                    startSpeechRecognition(call.arguments as? Map<*, *>, result)
                }

                "stopListening" -> {
                    stopSpeechRecognition(result)
                }

                "cancelListening" -> {
                    cancelSpeechRecognition()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            systemCalendarChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "upsertTodoReminder" -> {
                    upsertTodoReminder(call.arguments as? Map<*, *>, result)
                }

                "removeTodoReminder" -> {
                    removeTodoReminder(call.arguments as? Map<*, *>, result)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            todoReminderChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "upsertTodoReminder" -> {
                    val arguments = call.arguments as? Map<*, *>
                    val todoId = (arguments?.get("todoId") as? Number)?.toInt() ?: 0
                    val title = (arguments?.get("title") as? String)?.trim().orEmpty()
                    val triggerAtMillis =
                        (arguments?.get("triggerAtMillis") as? Number)?.toLong() ?: 0L
                    val dueAtMillis =
                        (arguments?.get("dueAtMillis") as? Number)?.toLong() ?: 0L
                    if (todoId <= 0 || title.isEmpty() || triggerAtMillis <= 0L || dueAtMillis <= 0L) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    TodoReminderScheduler.upsert(
                        applicationContext,
                        TodoReminderSpec(
                            todoId = todoId,
                            title = title,
                            description = (arguments?.get("description") as? String)?.trim(),
                            triggerAtMillis = triggerAtMillis,
                            dueAtMillis = dueAtMillis,
                            mode = (arguments?.get("mode") as? String)?.trim().orEmpty(),
                            presentationType = (arguments?.get("presentationType") as? String)
                                ?.trim()
                                .orEmpty(),
                            stickyNotification =
                                (arguments?.get("stickyNotification") as? Boolean) == true,
                            cancelOnOpen = (arguments?.get("cancelOnOpen") as? Boolean) != false,
                            callerName = (arguments?.get("callerName") as? String)?.trim(),
                            callerNumber = (arguments?.get("callerNumber") as? String)?.trim(),
                            callerLocation = (arguments?.get("callerLocation") as? String)?.trim(),
                            callerTag = (arguments?.get("callerTag") as? String)?.trim(),
                        ),
                    )
                    result.success(null)
                }

                "removeTodoReminder" -> {
                    val arguments = call.arguments as? Map<*, *>
                    val todoId = (arguments?.get("todoId") as? Number)?.toInt() ?: 0
                    if (todoId > 0) {
                        TodoReminderScheduler.remove(applicationContext, todoId)
                    }
                    result.success(null)
                }

                "getTodoReminderCapability" -> {
                    result.success(buildTodoReminderCapability())
                }

                "requestTodoReminderNotificationPermission" -> {
                    requestTodoReminderNotificationPermission(result)
                }

                "openTodoReminderExactAlarmSettings" -> {
                    openTodoReminderExactAlarmSettings()
                    result.success(null)
                }

                "consumePendingTodoLaunchId" -> {
                    result.success(pendingTodoLaunchId)
                }

                "consumePendingTodoAction" -> {
                    val todoId = pendingTodoLaunchId
                    val actionType = pendingTodoActionType
                    pendingTodoLaunchId = null
                    pendingTodoActionType = null
                    val pendingSnoozeMinutes = pendingTodoSnoozeMinutes
                    pendingTodoSnoozeMinutes = 10
                    if (todoId == null || todoId <= 0) {
                        result.success(null)
                    } else {
                        result.success(
                            mapOf(
                                "todoId" to todoId,
                                "type" to (actionType ?: "open"),
                                "snoozeMinutes" to pendingSnoozeMinutes,
                            ),
                        )
                    }
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            fakeCallChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleFakeCall" -> {
                    val spec = readFakeCallSpec(call.arguments as? Map<*, *>)
                    if (spec == null) {
                        result.success(
                            mapOf(
                                "nativeScheduled" to false,
                                "errorCode" to "invalid_args",
                            ),
                        )
                        return@setMethodCallHandler
                    }
                    val scheduled = FakeCallScheduler.schedule(applicationContext, spec)
                    result.success(
                        mapOf(
                            "nativeScheduled" to scheduled,
                            "errorCode" to if (scheduled) null else "schedule_failed",
                        ),
                    )
                }

                "cancelFakeCall" -> {
                    val arguments = call.arguments as? Map<*, *>
                    val callId = (arguments?.get("callId") as? Number)?.toInt() ?: 0
                    if (callId > 0) {
                        FakeCallScheduler.cancel(applicationContext, callId)
                    }
                    result.success(null)
                }

                "showFakeCallNow" -> {
                    val spec = readFakeCallSpec(call.arguments as? Map<*, *>)
                    if (spec == null) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val intent = FakeCallScheduler.buildActivityIntent(applicationContext, spec)
                    try {
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }

                "getFakeCallCapability" -> {
                    result.success(buildFakeCallCapability())
                }

                "requestFakeCallNotificationPermission" -> {
                    requestTodoReminderNotificationPermission(result)
                }

                "openFakeCallExactAlarmSettings" -> {
                    openTodoReminderExactAlarmSettings()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            systemAudioChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getPlaybackVolume" -> {
                    result.success(buildSystemAudioResult(
                        requestedRatio = (call.arguments as? Map<*, *>)?.let {
                            (it["recommendedRatio"] as? Number)?.toDouble() ?: 0.65
                        } ?: 0.65,
                    ))
                }

                "setPlaybackVolume" -> {
                    val requestedRatio = ((call.arguments as? Map<*, *>)?.get("targetRatio") as? Number)
                        ?.toDouble() ?: 0.65
                    result.success(setPlaybackVolume(requestedRatio))
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            lifeDisplayChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    setLifeDisplayState(call.arguments as? Map<*, *>)
                    result.success(null)
                }

                "setWallpaper" -> {
                    result.success(setLifeWallpaper(call.arguments as? Map<*, *>))
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            lifeDeviceChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getVibrationCapability" -> {
                    result.success(buildLifeVibrationCapability())
                }

                "playVibrationPattern" -> {
                    result.success(playLifeVibrationPattern(call.arguments as? Map<*, *>))
                }

                "cancelVibration" -> {
                    cancelLifeVibration()
                    result.success(null)
                }

                "getLightMeterSnapshot" -> {
                    result.success(buildLifeLightMeterSnapshot())
                }

                "getDeviceInfoSnapshot" -> {
                    result.success(buildLifeDeviceInfoSnapshot())
                }

                else -> result.notImplemented()
            }
        }
        TodoReminderScheduler.ensureNotificationChannels(applicationContext)
        FakeCallScheduler.ensureNotificationChannel(applicationContext)

    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == todoNotificationPermissionRequestCode) {
            val result = pendingTodoReminderPermissionResult
            pendingTodoReminderPermissionResult = null
            result?.success(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED,
            )
            return
        }
        if (requestCode != speechPermissionRequestCode) {
            if (requestCode != calendarPermissionRequestCode) {
                return
            }

            val result = pendingCalendarResult
            val method = pendingCalendarMethod
            val arguments = pendingCalendarArguments
            pendingCalendarResult = null
            pendingCalendarMethod = null
            pendingCalendarArguments = null
            if (result == null || method == null) {
                return
            }

            val granted =
                grantResults.isNotEmpty() &&
                    grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            if (!granted) {
                result.success(
                    buildCalendarResult(success = false, errorCode = "permission_denied"),
                )
                return
            }

            when (method) {
                "upsertTodoReminder" -> {
                    result.success(upsertTodoReminderInternal(arguments))
                }

                "removeTodoReminder" -> {
                    result.success(removeTodoReminderInternal(arguments))
                }

                else -> {
                    result.success(buildCalendarResult(success = false, errorCode = "failed"))
                }
            }
            return
        }

        val result = pendingSpeechStartResult
        val languageTag = pendingSpeechLanguageTag
        pendingSpeechStartResult = null
        pendingSpeechLanguageTag = null
        if (result == null) {
            return
        }

        val granted =
            grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            result.success(
                buildSpeechCommandResult(success = false, errorCode = "permission_denied"),
            )
            return
        }

        result.success(startSpeechRecognitionInternal(languageTag))
    }

    override fun onDestroy() {
        lexiconPackagePicker.close()
        unregisterLifeLightSensor()
        stopReminder()
        cancelSpeechRecognition()
        reminderTts?.shutdown()
        reminderTts = null
        super.onDestroy()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (lexiconPackagePicker.onActivityResult(requestCode, resultCode, data)) return
        if (requestCode != speechIntentRequestCode) {
            return
        }

        val shouldIgnore = ignoreNextSpeechIntentResult
        ignoreNextSpeechIntentResult = false
        speechListening = false
        speechUsingIntentActivity = false

        if (shouldIgnore) {
            clearSpeechState()
            return
        }

        updateSpeechTranscriptFromIntent(data)
        speechErrorCode = when {
            resultCode == RESULT_OK && speechTranscript.isNotBlank() -> null
            resultCode == RESULT_CANCELED -> "cancelled"
            else -> "no_match"
        }
        speechFinalized = true
        finishPendingSpeechStop(force = true)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        capturePendingTodoLaunch(intent)
    }

    private fun capturePendingTodoLaunch(intent: Intent?) {
        val todoId = intent?.getIntExtra("todoId", 0) ?: 0
        if (todoId > 0) {
            pendingTodoLaunchId = todoId
            pendingTodoActionType =
                intent?.getStringExtra("todoAction")?.trim()?.ifEmpty { "open" } ?: "open"
            pendingTodoSnoozeMinutes = intent?.getIntExtra("todoSnoozeMinutes", 10) ?: 10
        }
    }

    private fun buildTodoReminderCapability(): Map<String, Any?> {
        val notificationsGranted =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.POST_NOTIFICATIONS,
                ) == PackageManager.PERMISSION_GRANTED
        val exactAlarmSettingsAvailable = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        val exactAlarmGranted =
            !exactAlarmSettingsAvailable ||
                (getSystemService(Context.ALARM_SERVICE) as? AlarmManager)
                    ?.canScheduleExactAlarms() == true
        return mapOf(
            "notificationsGranted" to notificationsGranted,
            "notificationPermissionRequestable" to
                (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU),
            "exactAlarmGranted" to exactAlarmGranted,
            "exactAlarmSettingsAvailable" to exactAlarmSettingsAvailable,
        )
    }

    private fun buildFakeCallCapability(): Map<String, Any?> {
        return buildTodoReminderCapability() + mapOf(
            "nativeFullScreenSupported" to true,
        )
    }

    private fun readFakeCallSpec(arguments: Map<*, *>?): FakeCallSpec? {
        if (arguments == null) {
            return null
        }
        val callId = (arguments["callId"] as? Number)?.toInt() ?: 0
        val triggerAtMillis = (arguments["triggerAtMillis"] as? Number)?.toLong()
            ?: System.currentTimeMillis()
        if (callId <= 0) {
            return null
        }
        return FakeCallSpec(
            callId = callId,
            triggerAtMillis = triggerAtMillis,
            callerName = (arguments["callerName"] as? String)?.trim(),
            callerNumber = (arguments["callerNumber"] as? String)?.trim(),
            callerLocation = (arguments["callerLocation"] as? String)?.trim(),
            callerTag = (arguments["callerTag"] as? String)?.trim(),
            ringtoneEnabled = (arguments["ringtoneEnabled"] as? Boolean) != false,
            vibrationEnabled = (arguments["vibrationEnabled"] as? Boolean) != false,
            incomingBackgroundPath = (arguments["incomingBackgroundPath"] as? String)?.trim(),
            incomingBackgroundStyle = (arguments["incomingBackgroundStyle"] as? String)?.trim(),
            inCallBackgroundPath = (arguments["inCallBackgroundPath"] as? String)?.trim(),
            inCallBackgroundStyle = (arguments["inCallBackgroundStyle"] as? String)?.trim(),
        )
    }

    private fun buildSystemAudioResult(requestedRatio: Double): Map<String, Any?> {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val stream = AudioManager.STREAM_MUSIC
        val currentIndex = audioManager?.getStreamVolume(stream)
        val maxIndex = audioManager?.getStreamMaxVolume(stream)
        val minIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            audioManager?.getStreamMinVolume(stream)
        } else {
            0
        }
        val fixedVolume = audioManager?.isVolumeFixed == true
        val currentRatio =
            if (currentIndex != null && maxIndex != null && maxIndex > 0) currentIndex.toDouble() / maxIndex.toDouble() else 0.0
        val recommendedRatio = requestedRatio.coerceIn(0.0, 1.0)
        val recommendedIndex = if (maxIndex != null) {
            (recommendedRatio * maxIndex).toInt().coerceIn(minIndex ?: 0, maxIndex)
        } else {
            null
        }
        val currentDb = if (currentIndex != null && maxIndex != null && maxIndex > 0) {
            ((currentIndex.toDouble() / maxIndex.toDouble()) * 30.0) - 30.0
        } else {
            null
        }
        val recommendedDb = if (recommendedIndex != null && maxIndex != null && maxIndex > 0) {
            ((recommendedIndex.toDouble() / maxIndex.toDouble()) * 30.0) - 30.0
        } else {
            null
        }
        val canAutoApply = audioManager != null && !fixedVolume
        val needsAdjustment = currentRatio < recommendedRatio - 0.08 || currentRatio > recommendedRatio + 0.08
        return mapOf(
            "platformName" to "android",
            "currentRatio" to currentRatio,
            "recommendedRatio" to recommendedRatio,
            "canAutoApply" to canAutoApply,
            "fixedVolume" to fixedVolume,
            "isSupported" to true,
            "currentIndex" to currentIndex,
            "maxIndex" to maxIndex,
            "minIndex" to minIndex,
            "currentDb" to currentDb,
            "recommendedDb" to recommendedDb,
            "needsAdjustment" to needsAdjustment,
            "message" to if (needsAdjustment) "adjustment_recommended" else "ok",
        )
    }

    private fun setPlaybackVolume(targetRatio: Double): Map<String, Any?> {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return buildSystemAudioResult(targetRatio).plus("message" to "unavailable")
        val stream = AudioManager.STREAM_MUSIC
        val maxIndex = audioManager.getStreamMaxVolume(stream)
        val minIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            audioManager.getStreamMinVolume(stream)
        } else {
            0
        }
        if (audioManager.isVolumeFixed) {
            return buildSystemAudioResult(targetRatio).plus("message" to "fixed_volume")
        }
        val clampedRatio = targetRatio.coerceIn(0.0, 1.0)
        val targetIndex = (clampedRatio * maxIndex).toInt().coerceIn(minIndex, maxIndex)
        audioManager.setStreamVolume(stream, targetIndex, 0)
        return buildSystemAudioResult(targetRatio)
    }

    private fun setLifeDisplayState(arguments: Map<*, *>?) {
        val enabled = arguments?.get("enabled") as? Boolean ?: false
        val brightness = ((arguments?.get("brightness") as? Number)?.toFloat() ?: 1.0f)
            .coerceIn(0.0f, 1.0f)
        runOnUiThread {
            if (enabled) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                window.attributes = window.attributes.apply {
                    screenBrightness = brightness
                }
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                window.attributes = window.attributes.apply {
                    screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                }
            }
        }
    }

    private fun setLifeWallpaper(arguments: Map<*, *>?): Map<String, Any?> {
        val filePath = (arguments?.get("filePath") as? String)?.trim().orEmpty()
        val target = (arguments?.get("target") as? String)?.trim()?.lowercase(Locale.US) ?: "both"
        if (filePath.isEmpty()) {
            return buildLifeWallpaperResult(false, "invalid_args")
        }

        val file = File(filePath)
        if (!file.exists() || !file.isFile) {
            return buildLifeWallpaperResult(false, "file_not_found")
        }

        return try {
            val manager = WallpaperManager.getInstance(applicationContext)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val bitmap = BitmapFactory.decodeFile(file.absolutePath)
                    ?: return buildLifeWallpaperResult(false, "decode_failed")
                val flags = when (target) {
                    "home" -> WallpaperManager.FLAG_SYSTEM
                    "lock" -> WallpaperManager.FLAG_LOCK
                    else -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
                }
                try {
                    manager.setBitmap(bitmap, null, true, flags)
                } finally {
                    bitmap.recycle()
                }
            } else {
                if (target == "lock") {
                    return buildLifeWallpaperResult(false, "lock_unsupported")
                }
                file.inputStream().use { stream ->
                    @Suppress("DEPRECATION")
                    manager.setStream(stream)
                }
            }
            buildLifeWallpaperResult(true, null)
        } catch (error: Throwable) {
            buildLifeWallpaperResult(false, "failed", error.message)
        }
    }

    private fun buildLifeWallpaperResult(
        success: Boolean,
        errorCode: String?,
        errorMessage: String? = null,
    ): Map<String, Any?> {
        return mutableMapOf<String, Any?>(
            "success" to success,
            "errorCode" to errorCode,
        ).apply {
            if (!errorMessage.isNullOrBlank()) {
                put("errorMessage", errorMessage)
            }
        }
    }

    private fun requestTodoReminderNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        val granted =
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success(true)
            return
        }
        pendingTodoReminderPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            todoNotificationPermissionRequestCode,
        )
    }

    private fun openTodoReminderExactAlarmSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return
        }
        try {
            startActivity(
                Intent(
                    Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                    Uri.parse("package:$packageName"),
                ),
            )
        } catch (_: Throwable) {
            startActivity(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName"),
                ),
            )
        }
    }

    private fun playReminder(arguments: Map<*, *>?): Boolean {
        if (arguments == null) return false

        val haptic = arguments["haptic"] as? Boolean ?: false
        val sound = arguments["sound"] as? Boolean ?: false
        if (!haptic && !sound) {
            stopReminder()
            return false
        }

        val durationMs = ((arguments["durationMs"] as? Number)?.toLong() ?: 0L)
            .coerceIn(1000L, 60000L)
        val customSoundPath = (arguments["customSoundPath"] as? String)?.trim()
        val announcementText = (arguments["announcementText"] as? String)?.trim()
        val announcementLanguageTag =
            (arguments["announcementLanguageTag"] as? String)?.trim()

        stopReminder()

        var handled = false
        if (sound) {
            handled = startReminderTone(customSoundPath) || handled
        }
        if (haptic) {
            handled = startReminderVibration() || handled
        }
        if (!announcementText.isNullOrBlank()) {
            speakAnnouncement(announcementText, announcementLanguageTag)
        }
        scheduleReminderStop(durationMs)
        return handled
    }

    private fun startSpeechRecognition(
        arguments: Map<*, *>?,
        result: MethodChannel.Result,
    ) {
        if (pendingSpeechStopResult != null || pendingSpeechStartResult != null || speechListening) {
            result.success(buildSpeechCommandResult(success = false, errorCode = "busy"))
            return
        }

        val languageTag = readSpeechLanguageTag(arguments)
        if (
            ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) !=
                PackageManager.PERMISSION_GRANTED
        ) {
            pendingSpeechStartResult = result
            pendingSpeechLanguageTag = languageTag
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.RECORD_AUDIO),
                speechPermissionRequestCode,
            )
            return
        }

        result.success(startSpeechRecognitionInternal(languageTag))
    }

    private fun startSpeechRecognitionInternal(languageTag: String?): Map<String, Any?> {
        clearSpeechState()
        destroySpeechRecognizer()

        return try {
            val resolvedLanguageTag = resolveSpeechLocale(languageTag)
            val sessionToken = ++nextSpeechSessionToken
            speechLocale = resolvedLanguageTag
            activeSpeechSessionToken = sessionToken
            speechRecognizer = SpeechRecognizer.createSpeechRecognizer(applicationContext).also { recognizer ->
                recognizer.setRecognitionListener(createRecognitionListener(sessionToken))
            }

            val intent = buildSpeechRecognitionIntent(resolvedLanguageTag).apply {
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            }

            speechListening = true
            speechRecognizer?.startListening(intent)
            buildSpeechCommandResult(success = true, errorCode = null)
        } catch (error: Throwable) {
            destroySpeechRecognizer()
            clearSpeechState()
            if (canLaunchSpeechRecognitionIntent()) {
                return startSpeechRecognitionIntent(languageTag)
            }
            buildSpeechCommandResult(
                success = false,
                errorCode = if (SpeechRecognizer.isRecognitionAvailable(this)) "start_failed" else "unavailable",
                errorMessage = error.message,
            )
        }
    }

    private fun stopSpeechRecognition(result: MethodChannel.Result) {
        if (pendingSpeechStopResult != null) {
            result.success(buildSpeechRecognitionResult(errorCode = "busy"))
            return
        }

        if (speechFinalized || (speechRecognizer == null && (speechTranscript.isNotBlank() || !speechErrorCode.isNullOrBlank()))) {
            result.success(buildSpeechRecognitionResult())
            clearSpeechState()
            return
        }

        if (speechRecognizer == null) {
            result.success(buildSpeechRecognitionResult(errorCode = "not_listening"))
            return
        }

        pendingSpeechStopResult = result
        speechListening = false
        scheduleSpeechStopTimeout()

        try {
            speechRecognizer?.stopListening()
        } catch (error: Throwable) {
            cancelSpeechStopTimeout()
            pendingSpeechStopResult = null
            result.success(
                buildSpeechRecognitionResult(
                    errorCode = "stop_failed",
                    errorMessage = error.message,
                ),
            )
            destroySpeechRecognizer()
            clearSpeechState()
        }
    }

    private fun cancelSpeechRecognition() {
        cancelSpeechStopTimeout()
        ignoreNextSpeechIntentResult = speechUsingIntentActivity

        try {
            speechRecognizer?.cancel()
        } catch (_: Throwable) {
            // Best-effort cleanup.
        }
        destroySpeechRecognizer()

        pendingSpeechStartResult?.success(
            buildSpeechCommandResult(success = false, errorCode = "cancelled"),
        )
        pendingSpeechStartResult = null
        pendingSpeechLanguageTag = null

        pendingSpeechStopResult?.let { stopResult ->
            speechErrorCode = "cancelled"
            speechFinalized = true
            stopResult.success(buildSpeechRecognitionResult())
        }
        pendingSpeechStopResult = null
        clearSpeechState()
    }

    private fun createRecognitionListener(sessionToken: Long): RecognitionListener {
        return object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) = Unit

            override fun onBeginningOfSpeech() = Unit

            override fun onRmsChanged(rmsdB: Float) = Unit

            override fun onBufferReceived(buffer: ByteArray?) = Unit

            override fun onEndOfSpeech() {
                if (!isActiveSpeechSession(sessionToken)) {
                    return
                }
                speechListening = false
            }

            override fun onError(error: Int) {
                if (!isActiveSpeechSession(sessionToken)) {
                    return
                }
                speechErrorCode = mapSpeechErrorCode(error)
                speechFinalized = true
                speechListening = false
                destroySpeechRecognizer()
                finishPendingSpeechStop(force = true)
            }

            override fun onResults(results: Bundle?) {
                if (!isActiveSpeechSession(sessionToken)) {
                    return
                }
                updateSpeechTranscript(results)
                speechErrorCode = null
                speechFinalized = true
                speechListening = false
                destroySpeechRecognizer()
                finishPendingSpeechStop(force = true)
            }

            override fun onPartialResults(partialResults: Bundle?) {
                if (!isActiveSpeechSession(sessionToken)) {
                    return
                }
                updateSpeechTranscript(partialResults)
            }

            override fun onEvent(eventType: Int, params: Bundle?) = Unit
        }
    }

    private fun isActiveSpeechSession(sessionToken: Long): Boolean {
        return activeSpeechSessionToken == sessionToken
    }

    private fun finishPendingSpeechStop(force: Boolean) {
        if (!force || pendingSpeechStopResult == null) {
            return
        }
        cancelSpeechStopTimeout()
        val stopResult = pendingSpeechStopResult
        pendingSpeechStopResult = null
        destroySpeechRecognizer()
        stopResult?.success(buildSpeechRecognitionResult())
        clearSpeechState()
    }

    private fun scheduleSpeechStopTimeout() {
        cancelSpeechStopTimeout()
        val runnable = Runnable {
            speechFinalized = true
            finishPendingSpeechStop(force = true)
        }
        speechStopTimeoutRunnable = runnable
        speechHandler.postDelayed(runnable, 1800L)
    }

    private fun cancelSpeechStopTimeout() {
        speechStopTimeoutRunnable?.let(speechHandler::removeCallbacks)
        speechStopTimeoutRunnable = null
    }

    private fun updateSpeechTranscript(results: Bundle?) {
        val matches = results
            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?: emptyList()
        if (matches.isNotEmpty()) {
            speechTranscript = matches.first()
        }
    }

    private fun updateSpeechTranscriptFromIntent(data: Intent?) {
        val matches = data
            ?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?: emptyList()
        if (matches.isNotEmpty()) {
            speechTranscript = matches.first()
        }
    }

    private fun readSpeechLanguageTag(arguments: Map<*, *>?): String? {
        return (arguments?.get("languageTag") as? String)
            ?.trim()
            ?.replace('_', '-')
            ?.takeIf { it.isNotEmpty() }
    }

    private fun canLaunchSpeechRecognitionIntent(): Boolean {
        val intent = buildSpeechRecognitionIntent(languageTag = null)
        return intent.resolveActivity(packageManager) != null
    }

    private fun buildSpeechRecognitionIntent(languageTag: String?): Intent {
        val resolvedLanguageTag = resolveSpeechLocale(languageTag)
        return Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_PROMPT, "Speak now")
            if (!resolvedLanguageTag.isNullOrBlank()) {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, resolvedLanguageTag)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, resolvedLanguageTag)
            }
        }
    }

    private fun startSpeechRecognitionIntent(languageTag: String?): Map<String, Any?> {
        if (!canLaunchSpeechRecognitionIntent()) {
            return buildSpeechCommandResult(success = false, errorCode = "unavailable")
        }

        clearSpeechState()
        speechLocale = resolveSpeechLocale(languageTag)
        speechUsingIntentActivity = true
        speechListening = true
        ignoreNextSpeechIntentResult = false

        return try {
            startActivityForResult(buildSpeechRecognitionIntent(languageTag), speechIntentRequestCode)
            buildSpeechCommandResult(success = true, errorCode = null)
        } catch (error: Throwable) {
            clearSpeechState()
            buildSpeechCommandResult(
                success = false,
                errorCode = "start_failed",
                errorMessage = error.message,
            )
        }
    }

    private fun resolveSpeechLocale(languageTag: String?): String? {
        val raw = languageTag?.trim()?.replace('_', '-') ?: ""
        if (raw.isEmpty() || raw.equals("auto", ignoreCase = true) || raw.equals("system", ignoreCase = true)) {
            return Locale.getDefault().toLanguageTag()
        }

        val normalized = when (raw.lowercase(Locale.US)) {
            "en" -> "en-US"
            "en-gb" -> "en-GB"
            "zh", "zh-cn", "zh-hans" -> "zh-CN"
            "zh-tw", "zh-hk", "zh-hant" -> "zh-TW"
            "ja" -> "ja-JP"
            "ko" -> "ko-KR"
            "de" -> "de-DE"
            "fr" -> "fr-FR"
            "es" -> "es-ES"
            "pt" -> "pt-BR"
            "it" -> "it-IT"
            "ru" -> "ru-RU"
            else -> raw
        }
        val locale = Locale.forLanguageTag(normalized)
        return locale.toLanguageTag().takeIf { it.isNotBlank() } ?: normalized
    }

    private fun buildSpeechCommandResult(
        success: Boolean,
        errorCode: String?,
        errorMessage: String? = null,
    ): Map<String, Any?> {
        return mutableMapOf<String, Any?>(
            "success" to success,
            "errorCode" to errorCode,
        ).apply {
            if (!errorMessage.isNullOrBlank()) {
                put("errorMessage", errorMessage)
            }
        }
    }

    private fun buildSpeechRecognitionResult(
        errorCode: String? = null,
        errorMessage: String? = null,
    ): Map<String, Any?> {
        val text = speechTranscript.trim()
        val resolvedErrorCode = when {
            !errorCode.isNullOrBlank() -> errorCode
            text.isNotEmpty() -> null
            !speechErrorCode.isNullOrBlank() -> speechErrorCode
            else -> "no_match"
        }
        return mutableMapOf<String, Any?>(
            "success" to (text.isNotEmpty() && resolvedErrorCode == null),
            "text" to text.takeIf { it.isNotEmpty() },
            "locale" to speechLocale,
            "errorCode" to resolvedErrorCode,
        ).apply {
            if (!errorMessage.isNullOrBlank()) {
                put("errorMessage", errorMessage)
            }
        }
    }

    private fun clearSpeechState() {
        speechTranscript = ""
        speechLocale = null
        speechErrorCode = null
        speechListening = false
        speechFinalized = false
        speechUsingIntentActivity = false
        activeSpeechSessionToken = null
    }

    private fun destroySpeechRecognizer() {
        try {
            speechRecognizer?.destroy()
        } catch (_: Throwable) {
            // Best-effort cleanup.
        } finally {
            speechRecognizer = null
        }
    }

    private fun mapSpeechErrorCode(error: Int): String {
        return when (error) {
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission_denied"
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "busy"
            SpeechRecognizer.ERROR_NO_MATCH,
            SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
            -> "no_match"
            SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
            SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE,
            -> "language_not_supported"
            SpeechRecognizer.ERROR_NETWORK,
            SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
            SpeechRecognizer.ERROR_SERVER,
            -> "unavailable"
            else -> "failed"
        }
    }

    private fun upsertTodoReminder(
        arguments: Map<*, *>?,
        result: MethodChannel.Result,
    ) {
        if (pendingCalendarResult != null) {
            result.success(buildCalendarResult(success = false, errorCode = "busy"))
            return
        }

        if (!ensureCalendarPermissions(arguments, result, "upsertTodoReminder")) {
            return
        }

        result.success(upsertTodoReminderInternal(arguments))
    }

    private fun removeTodoReminder(
        arguments: Map<*, *>?,
        result: MethodChannel.Result,
    ) {
        if (pendingCalendarResult != null) {
            result.success(buildCalendarResult(success = false, errorCode = "busy"))
            return
        }

        if (!ensureCalendarPermissions(arguments, result, "removeTodoReminder")) {
            return
        }

        result.success(removeTodoReminderInternal(arguments))
    }

    private fun ensureCalendarPermissions(
        arguments: Map<*, *>?,
        result: MethodChannel.Result,
        method: String,
    ): Boolean {
        val hasReadPermission =
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALENDAR) ==
                PackageManager.PERMISSION_GRANTED
        val hasWritePermission =
            ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_CALENDAR) ==
                PackageManager.PERMISSION_GRANTED
        if (hasReadPermission && hasWritePermission) {
            return true
        }

        pendingCalendarResult = result
        pendingCalendarMethod = method
        pendingCalendarArguments = arguments
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
            calendarPermissionRequestCode,
        )
        return false
    }

    private fun upsertTodoReminderInternal(arguments: Map<*, *>?): Map<String, Any?> {
        if (arguments == null) {
            return buildCalendarResult(success = false, errorCode = "invalid_args")
        }

        val title = (arguments["title"] as? String)?.trim().orEmpty()
        val startAtMillis = (arguments["startAtMillis"] as? Number)?.toLong()
        val endAtMillis = (arguments["endAtMillis"] as? Number)?.toLong()
        if (title.isEmpty() || startAtMillis == null) {
            return buildCalendarResult(success = false, errorCode = "invalid_args")
        }

        val calendarId = resolveWritableCalendarId()
            ?: return buildCalendarResult(success = false, errorCode = "unavailable")
        val description = (arguments["description"] as? String)?.trim()
        val resolvedEndAtMillis =
            (endAtMillis ?: (startAtMillis + 30L * 60L * 1000L))
                .coerceAtLeast(startAtMillis + 60_000L)
        val reminderSpecs = readCalendarReminderSpecs(arguments)
        var eventId = (arguments["eventId"] as? String)?.trim()?.toLongOrNull()

        return try {
            val values = ContentValues().apply {
                put(CalendarContract.Events.CALENDAR_ID, calendarId)
                put(CalendarContract.Events.TITLE, title)
                put(CalendarContract.Events.DTSTART, startAtMillis)
                put(CalendarContract.Events.DTEND, resolvedEndAtMillis)
                put(CalendarContract.Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
                put(CalendarContract.Events.HAS_ALARM, if (reminderSpecs.isNotEmpty()) 1 else 0)
                if (!description.isNullOrBlank()) {
                    put(CalendarContract.Events.DESCRIPTION, description)
                }
            }

            if (eventId != null) {
                val eventUri = ContentUris.withAppendedId(
                    CalendarContract.Events.CONTENT_URI,
                    eventId,
                )
                val updated = contentResolver.update(eventUri, values, null, null)
                if (updated <= 0) {
                    eventId = null
                }
            }

            if (eventId == null) {
                val insertedUri = contentResolver.insert(CalendarContract.Events.CONTENT_URI, values)
                    ?: return buildCalendarResult(success = false, errorCode = "failed")
                eventId = ContentUris.parseId(insertedUri)
            }

            syncCalendarReminders(eventId!!, reminderSpecs)
            buildCalendarResult(
                success = true,
                errorCode = null,
                eventId = eventId.toString(),
            )
        } catch (_: SecurityException) {
            buildCalendarResult(success = false, errorCode = "permission_denied")
        } catch (error: Throwable) {
            buildCalendarResult(
                success = false,
                errorCode = "failed",
                errorMessage = error.message,
            )
        }
    }

    private fun removeTodoReminderInternal(arguments: Map<*, *>?): Map<String, Any?> {
        val eventId = (arguments?.get("eventId") as? String)?.trim()?.toLongOrNull()
            ?: return buildCalendarResult(success = true, errorCode = "not_found")

        return try {
            val deleted = contentResolver.delete(
                ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, eventId),
                null,
                null,
            )
            if (deleted > 0) {
                buildCalendarResult(success = true, errorCode = null)
            } else {
                buildCalendarResult(success = true, errorCode = "not_found")
            }
        } catch (_: SecurityException) {
            buildCalendarResult(success = false, errorCode = "permission_denied")
        } catch (error: Throwable) {
            buildCalendarResult(
                success = false,
                errorCode = "failed",
                errorMessage = error.message,
            )
        }
    }

    private fun resolveWritableCalendarId(): Long? {
        val projection = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.IS_PRIMARY,
        )
        val selection =
            "${CalendarContract.Calendars.VISIBLE} = 1 AND " +
                "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ?"
        val selectionArgs = arrayOf(
            CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR.toString(),
        )

        contentResolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            "${CalendarContract.Calendars.IS_PRIMARY} DESC, ${CalendarContract.Calendars._ID} ASC",
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                return cursor.getLong(0)
            }
        }
        return null
    }

    private fun syncCalendarReminders(eventId: Long, reminderSpecs: List<CalendarReminderSpec>) {
        contentResolver.delete(
            CalendarContract.Reminders.CONTENT_URI,
            "${CalendarContract.Reminders.EVENT_ID} = ?",
            arrayOf(eventId.toString()),
        )
        if (reminderSpecs.isEmpty()) {
            return
        }
        for (reminder in reminderSpecs) {
            insertCalendarReminder(
                eventId = eventId,
                minutes = reminder.minutes,
                method = reminder.method,
            )
        }
    }

    private fun insertCalendarReminder(eventId: Long, minutes: Int, method: Int): Boolean {
        val reminderValues = ContentValues().apply {
            put(CalendarContract.Reminders.EVENT_ID, eventId)
            put(CalendarContract.Reminders.MINUTES, minutes.coerceAtLeast(0))
            put(CalendarContract.Reminders.METHOD, method)
        }
        return try {
            contentResolver.insert(CalendarContract.Reminders.CONTENT_URI, reminderValues) != null
        } catch (_: Throwable) {
            false
        }
    }

    private fun readCalendarReminderSpecs(arguments: Map<*, *>?): List<CalendarReminderSpec> {
        val reminderSpecs = linkedMapOf<String, CalendarReminderSpec>()
        val notificationOffsets = readCalendarReminderOffsets(arguments, "notificationOffsetsMinutes")
        val alarmOffsets = readCalendarReminderOffsets(arguments, "alarmOffsetsMinutes")

        if (alarmOffsets.isNotEmpty()) {
            for (minutes in alarmOffsets) {
                val safeMinutes = minutes.coerceAtLeast(0)
                reminderSpecs["${CalendarContract.Reminders.METHOD_ALARM}:$safeMinutes"] =
                    buildCalendarReminderSpec(
                        minutes = safeMinutes,
                        method = CalendarContract.Reminders.METHOD_ALARM,
                    )
            }
        } else if (notificationOffsets.isNotEmpty()) {
            for (minutes in notificationOffsets) {
                val safeMinutes = minutes.coerceAtLeast(0)
                reminderSpecs["${CalendarContract.Reminders.METHOD_ALERT}:$safeMinutes"] =
                    buildCalendarReminderSpec(
                        minutes = safeMinutes,
                        method = CalendarContract.Reminders.METHOD_ALERT,
                    )
            }
        } else {
            for (minutes in readCalendarReminderOffsets(arguments, "reminderOffsetsMinutes")) {
                val safeMinutes = minutes.coerceAtLeast(0)
                reminderSpecs["${CalendarContract.Reminders.METHOD_ALERT}:$safeMinutes"] =
                    buildCalendarReminderSpec(
                        minutes = safeMinutes,
                        method = CalendarContract.Reminders.METHOD_ALERT,
                    )
            }
        }

        return reminderSpecs.values.toList()
    }

    private fun buildCalendarReminderSpec(minutes: Int, method: Int): CalendarReminderSpec {
        return CalendarReminderSpec(
            minutes = minutes.coerceAtLeast(0),
            method = method,
        )
    }

    private fun readCalendarReminderOffsets(
        arguments: Map<*, *>?,
        key: String,
    ): List<Int> {
        val rawOffsets = arguments?.get(key) as? List<*> ?: return emptyList()
        val offsets = mutableListOf<Int>()
        for (item in rawOffsets) {
            val parsed =
                when (item) {
                    is Number -> item.toInt()
                    else -> item?.toString()?.trim()?.toIntOrNull()
                } ?: continue
            val safeMinutes = parsed.coerceAtLeast(0)
            if (!offsets.contains(safeMinutes)) {
                offsets.add(safeMinutes)
            }
        }
        offsets.sort()
        return offsets
    }

    private fun buildCalendarResult(
        success: Boolean,
        errorCode: String?,
        eventId: String? = null,
        errorMessage: String? = null,
    ): Map<String, Any?> {
        return mutableMapOf<String, Any?>(
            "success" to success,
            "errorCode" to errorCode,
            "eventId" to eventId,
        ).apply {
            if (!errorMessage.isNullOrBlank()) {
                put("errorMessage", errorMessage)
            }
        }
    }

    private fun speakAnnouncement(text: String, languageTag: String?) {
        val cleanText = text.trim()
        if (cleanText.isEmpty()) return

        val tts = reminderTts
        if (tts == null) {
            pendingAnnouncementText = cleanText
            pendingAnnouncementLanguageTag = languageTag
            reminderTts = TextToSpeech(applicationContext) { status ->
                reminderTtsReady = status == TextToSpeech.SUCCESS
                if (!reminderTtsReady) return@TextToSpeech
                val pendingText = pendingAnnouncementText
                val pendingLanguage = pendingAnnouncementLanguageTag
                pendingAnnouncementText = null
                pendingAnnouncementLanguageTag = null
                if (!pendingText.isNullOrBlank()) {
                    speakAnnouncement(pendingText, pendingLanguage)
                }
            }
            return
        }

        if (!reminderTtsReady) {
            pendingAnnouncementText = cleanText
            pendingAnnouncementLanguageTag = languageTag
            return
        }

        languageTag
            ?.takeIf { it.isNotBlank() }
            ?.let { tag ->
                val locale = Locale.forLanguageTag(tag)
                val availability = tts.isLanguageAvailable(locale)
                if (availability >= TextToSpeech.LANG_AVAILABLE) {
                    tts.language = locale
                }
            }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            tts.speak(cleanText, TextToSpeech.QUEUE_FLUSH, null, "focus_reminder")
        } else {
            @Suppress("DEPRECATION")
            tts.speak(cleanText, TextToSpeech.QUEUE_FLUSH, null)
        }
    }

    private fun startReminderTone(customSoundPath: String?): Boolean {
        val ringtone = createReminderRingtone(customSoundPath) ?: return false
        return try {
            ringtone.play()
            reminderRingtone = ringtone
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun createReminderRingtone(customSoundPath: String?): Ringtone? {
        val customUri = customSoundPath
            ?.takeIf { it.isNotBlank() }
            ?.let { path ->
                val file = File(path)
                if (file.exists()) Uri.fromFile(file) else null
            }
        val defaultUri =
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val targetUri = customUri ?: defaultUri ?: return null
        val ringtone = RingtoneManager.getRingtone(applicationContext, targetUri) ?: return null

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            ringtone.audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            ringtone.isLooping = true
        }
        return ringtone
    }

    private fun startReminderVibration(): Boolean {
        val vibrator = resolveVibrator() ?: return false
        if (!vibrator.hasVibrator()) return false

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(
                    VibrationEffect.createWaveform(
                        longArrayOf(0, 280, 180, 420),
                        0,
                    ),
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(longArrayOf(0, 280, 180, 420), 0)
            }
            reminderVibrator = vibrator
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun resolveVibrator(): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    private fun buildLifeVibrationCapability(): Map<String, Any?> {
        val vibrator = resolveVibrator()
        return mapOf(
            "platform" to "android",
            "hasVibrator" to (vibrator?.hasVibrator() == true),
            "supportsWaveform" to (vibrator?.hasVibrator() == true),
            "supportsAmplitudeControl" to
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vibrator?.hasAmplitudeControl() == true
                } else {
                    false
                },
        )
    }

    private fun buildLifeLightMeterSnapshot(): Map<String, Any?> {
        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
            ?: return mapOf("supported" to false, "errorCode" to "sensor_manager_unavailable")
        val sensor = sensorManager.getDefaultSensor(Sensor.TYPE_LIGHT)
            ?: return mapOf(
                "supported" to false,
                "platform" to "android",
                "errorCode" to "light_sensor_unavailable",
            )
        ensureLifeLightSensor(sensorManager, sensor)
        return mapOf(
            "supported" to true,
            "platform" to "android",
            "lux" to lifeLightLux,
            "timestampMillis" to lifeLightTimestampMillis,
            "sensorName" to (lifeLightSensorName ?: sensor.name),
            "maxRange" to sensor.maximumRange,
            "minDelayMicros" to sensor.minDelay,
        )
    }

    private fun ensureLifeLightSensor(sensorManager: SensorManager, sensor: Sensor) {
        if (lifeLightSensorListener != null) {
            return
        }
        lifeLightSensorName = sensor.name
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent?) {
                val value = event?.values?.firstOrNull() ?: return
                lifeLightLux = value
                lifeLightTimestampMillis = System.currentTimeMillis()
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
        }
        lifeLightSensorListener = listener
        sensorManager.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)
    }

    private fun unregisterLifeLightSensor() {
        val listener = lifeLightSensorListener ?: return
        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        sensorManager?.unregisterListener(listener)
        lifeLightSensorListener = null
    }

    private fun buildLifeDeviceInfoSnapshot(): Map<String, Any?> {
        val displayMetrics = resources.displayMetrics
        val memoryInfo = ActivityManager.MemoryInfo()
        val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        activityManager?.getMemoryInfo(memoryInfo)
        return mapOf(
            "supported" to true,
            "platform" to "android",
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "systemVersion" to Build.VERSION.RELEASE,
            "sdkInt" to Build.VERSION.SDK_INT,
            "batteryLevel" to readLifeBatteryLevel(),
            "batteryStatus" to readLifeBatteryStatus(),
            "screenWidthPx" to displayMetrics.widthPixels,
            "screenHeightPx" to displayMetrics.heightPixels,
            "density" to displayMetrics.density,
            "scaledDensity" to displayMetrics.scaledDensity,
            "totalMemoryBytes" to if (memoryInfo.totalMem > 0) memoryInfo.totalMem else null,
            "freeMemoryBytes" to if (memoryInfo.availMem > 0) memoryInfo.availMem else null,
            "thermalState" to if (memoryInfo.lowMemory) "lowMemory" else "normal",
        )
    }

    private fun readLifeBatteryLevel(): Int? {
        val batteryManager = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            ?: return null
        val level = batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        return if (level >= 0) level else null
    }

    private fun readLifeBatteryStatus(): String {
        val statusIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        return when (statusIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1)) {
            BatteryManager.BATTERY_STATUS_CHARGING -> "charging"
            BatteryManager.BATTERY_STATUS_FULL -> "full"
            BatteryManager.BATTERY_STATUS_DISCHARGING -> "discharging"
            BatteryManager.BATTERY_STATUS_NOT_CHARGING -> "notCharging"
            else -> "unknown"
        }
    }

    private fun playLifeVibrationPattern(arguments: Map<*, *>?): Boolean {
        val vibrator = resolveVibrator() ?: return false
        if (!vibrator.hasVibrator()) {
            return false
        }

        val timings = (arguments?.get("timingsMs") as? List<*>)?.mapNotNull {
            when (it) {
                is Number -> it.toLong().coerceAtLeast(0L)
                else -> it?.toString()?.trim()?.toLongOrNull()?.coerceAtLeast(0L)
            }
        } ?: emptyList()
        if (timings.isEmpty()) {
            return false
        }

        val amplitudes = (arguments?.get("amplitudes") as? List<*>)?.mapNotNull {
            when (it) {
                is Number -> it.toInt().coerceIn(0, 255)
                else -> it?.toString()?.trim()?.toIntOrNull()?.coerceIn(0, 255)
            }
        } ?: emptyList()

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val amplitudeArray =
                    LongArray(timings.size) { index ->
                        timings[index]
                    }
                val amplitudeControl =
                    IntArray(timings.size) { index ->
                        amplitudes.getOrNull(index) ?: if (index % 2 == 0) 0 else VibrationEffect.DEFAULT_AMPLITUDE
                    }
                vibrator.vibrate(
                    VibrationEffect.createWaveform(amplitudeArray, amplitudeControl, -1),
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(
                    timings.toLongArray(),
                    -1,
                )
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun cancelLifeVibration() {
        try {
            resolveVibrator()?.cancel()
        } catch (_: Throwable) {
            // Best-effort cleanup only.
        }
    }

    private fun scheduleReminderStop(durationMs: Long) {
        stopReminderRunnable?.let(reminderHandler::removeCallbacks)
        val runnable = Runnable { stopReminder() }
        stopReminderRunnable = runnable
        reminderHandler.postDelayed(runnable, durationMs)
    }

    private fun stopReminder() {
        stopReminderRunnable?.let(reminderHandler::removeCallbacks)
        stopReminderRunnable = null

        try {
            reminderRingtone?.stop()
        } catch (_: Throwable) {
            // Best-effort cleanup.
        } finally {
            reminderRingtone = null
        }

        try {
            reminderVibrator?.cancel()
        } catch (_: Throwable) {
            // Best-effort cleanup.
        } finally {
            reminderVibrator = null
        }

        try {
            reminderTts?.stop()
        } catch (_: Throwable) {
            // Best-effort cleanup.
        }
    }
}
