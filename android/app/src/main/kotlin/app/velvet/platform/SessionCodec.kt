package app.velvet.platform

import app.velvet.bluetooth.DeviceSnapshot
import app.velvet.core.IntensityStyle
import app.velvet.core.PatternFlow
import app.velvet.core.PatternSource
import app.velvet.core.PatternSpec
import app.velvet.core.SessionLimits
import app.velvet.core.SessionMode
import app.velvet.core.SessionRecord
import app.velvet.core.SessionSnapshot
import app.velvet.core.TransitionStyle
import app.velvet.core.Waveform
import org.json.JSONArray
import org.json.JSONObject

/** Conversions between core models and channel maps / JSON. Strict: unknown values are rejected. */
object SessionCodec {
    fun specToMap(spec: PatternSpec): Map<String, Any> = mapOf(
        "style" to spec.style.name,
        "waveform" to spec.waveform.name,
        "flow" to spec.flow.name,
        "mode" to spec.mode.name,
        "targetLevel" to spec.targetLevel,
        "variationSeed" to spec.variationSeed,
        "source" to spec.source.name,
    )

    fun specFromMap(map: Map<*, *>): PatternSpec = PatternSpec(
        style = IntensityStyle.valueOf(map["style"] as String),
        waveform = Waveform.valueOf(map["waveform"] as String),
        flow = PatternFlow.valueOf(map["flow"] as String),
        mode = SessionMode.valueOf(map["mode"] as String),
        targetLevel = (map["targetLevel"] as Number).toDouble(),
        variationSeed = (map["variationSeed"] as Number).toInt(),
        source = (map["source"] as String?)?.let(PatternSource::valueOf) ?: PatternSource.PATTERN,
    )

    fun limitsFromMap(map: Map<*, *>): SessionLimits = SessionLimits(
        sessionLimitMs = (map["sessionLimitMs"] as Number).toLong(),
        intensityCap = (map["intensityCap"] as Number).toDouble(),
        dailyRemainingMs = (map["dailyRemainingMs"] as Number?)?.toLong(),
        breakReminderIntervalMs = (map["breakReminderIntervalMs"] as Number?)?.toLong(),
        channelShares = (map["channelShares"] as List<*>?)?.map { (it as Number).toDouble() },
    )

    /** Missing means the default; an unknown name is rejected. */
    fun transitionFrom(name: String?): TransitionStyle =
        if (name == null) TransitionStyle.DEFAULT else TransitionStyle.valueOf(name)

    fun snapshotToMap(s: SessionSnapshot): Map<String, Any?> = mapOf(
        "phase" to s.phase.name,
        "sessionId" to s.sessionId,
        "sessionName" to s.sessionName,
        "startedAtWallMs" to s.startedAtWallMs,
        "elapsedMs" to s.elapsedMs,
        "effectiveLimitMs" to s.effectiveLimitMs,
        "spec" to s.spec?.let(::specToMap),
        "currentPercent" to s.currentPercent,
        "capPercent" to s.capPercent,
        "stopReason" to s.stopReason?.name,
        "stopConfirmation" to s.stopConfirmation?.name,
        "breakReminderCount" to s.breakReminderCount,
        "channelPercents" to s.channelPercents,
        "standaloneStop" to s.standaloneStop,
    )

    fun deviceToMap(d: DeviceSnapshot): Map<String, Any?> = mapOf(
        "linkState" to d.linkState.name,
        "address" to d.address,
        "advertisedName" to d.advertisedName,
        "modelCode" to d.modelCode,
        "modelName" to d.modelName,
        "batteryPercent" to d.batteryPercent,
        "error" to d.error,
        "simulated" to d.simulated,
        "capabilities" to d.capabilities?.let {
            mapOf(
                "maxIntensityStep" to it.maxIntensityStep,
                "reportsBattery" to it.reportsBattery,
                "acknowledgesCommands" to it.acknowledgesCommands,
                "verifiedDeviceSideTimeout" to it.verifiedDeviceSideTimeout,
                "safetyValidated" to it.safetyValidated,
                "vibrationMotors" to it.vibrationMotors,
                "channels" to it.channels.map { c ->
                    mapOf("label" to c.label, "placement" to c.placement, "maxStep" to c.maxStep)
                },
            )
        },
    )

    fun recordToJson(r: SessionRecord): String = JSONObject().apply {
        put("schema", RECORD_SCHEMA)
        put("sessionId", r.sessionId)
        put("sessionName", r.sessionName)
        put("startedAtWallMs", r.startedAtWallMs)
        put("durationMs", r.durationMs)
        put("durationApproximate", r.durationApproximate)
        put("stopReason", r.stopReason.name)
        put("stopConfirmation", r.stopConfirmation.name)
        put("spec", r.spec?.let { JSONObject(specToMap(it)) } ?: JSONObject.NULL)
        put("deviceModel", r.deviceModel ?: JSONObject.NULL)
        put("peakPercent", r.peakPercent)
        put("averagePercent", r.averagePercent)
        put("samples", JSONArray(r.samples))
        put("sampleIntervalMs", r.sampleIntervalMs)
        // Optional and additive: single-motor records and older readers are unchanged.
        if (r.channels.isNotEmpty()) {
            put(
                "channels",
                JSONArray(
                    r.channels.map { c ->
                        JSONObject().apply {
                            put("label", c.label)
                            put("peakPercent", c.peakPercent)
                            put("averagePercent", c.averagePercent)
                            put("samples", JSONArray(c.samples))
                        }
                    },
                ),
            )
        }
    }.toString()

    /** Marker written while a session is active, so a killed process can be reported honestly. */
    fun markerToJson(s: SessionSnapshot): String = JSONObject().apply {
        put("sessionId", s.sessionId)
        put("sessionName", s.sessionName ?: "")
        put("startedAtWallMs", s.startedAtWallMs ?: 0L)
        put("elapsedMs", s.elapsedMs)
        put("spec", s.spec?.let { JSONObject(specToMap(it)) } ?: JSONObject.NULL)
    }.toString()

    const val RECORD_SCHEMA = 1
}
