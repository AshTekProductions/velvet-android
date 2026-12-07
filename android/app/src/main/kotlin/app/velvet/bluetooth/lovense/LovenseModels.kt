package app.velvet.bluetooth.lovense

import app.velvet.core.ActuatorChannel

/**
 * How Velvet drives a model's vibration. Every scheme comes from the Buttplug.io
 * Lovense implementation (BSD-3-Clause), crates/buttplug_server/src/device/
 * protocol_impl/lovense (commit 7f0c06e, 2026-07-22). Velvet only ever commands
 * vibration; other actuators (rotation, finger motion,
 * pumps, thrusting) are never started.
 */
enum class OutputScheme {
    /** One vibration motor: "Vibrate:N;" (LovenseSingleActuator / RotateVibrator vibration). */
    SINGLE,

    /** Two vibration motors, each addressed: "Vibrate1:N;" then "Vibrate2:N;" (LovenseDualActuator). */
    DUAL,

    /**
     * Flexer firmware 3+: one packet "Mply:internal:external:finger;" (LovenseMultiActuator).
     * Both vibrators get their own level in the same packet; finger motion is always 0.
     */
    FLEXER_MPLY,
}

/** Honest compatibility status, shown in Settings › About › Supported devices. */
enum class CompatibilityStatus {
    /** Velvet has controlled and stopped this model on real hardware. */
    HARDWARE_VALIDATED,

    /** Protocol implemented from published evidence; physical testing outstanding. */
    PROTOCOL_IMPLEMENTED,

    /** Not controlled: identifier, protocol or behaviour not yet established. */
    UNDER_INVESTIGATION,

    /** Not controlled, by design (for example motorised or air-pump hardware). */
    UNSUPPORTED,
}

data class LovenseModel(
    /** Exact DeviceType identifier the device reports, or null if not yet known. */
    val identifier: String?,
    val name: String,
    /** Other product names believed to report the same identifier. */
    val alsoCovers: List<String> = emptyList(),
    val scheme: OutputScheme?,
    val status: CompatibilityStatus,
    val vibrationMotors: Int,
    /** Plain-language capabilities, limits and evidence. */
    val notes: String,
    /** Firmware must be at least this (from the DeviceType reply), if set. */
    val minFirmware: Int? = null,
) {
    /**
     * Independently addressable channels, in protocol order. Placement is left
     * unset until it has been verified on the physical device.
     */
    val channels: List<ActuatorChannel>
        get() = if (scheme == null) emptyList() else ActuatorChannel.numbered(vibrationMotors, LovenseProtocol.MAX_VIBRATE_STEP)

    /** How each channel is addressed on the wire, e.g. "Vibrate1". */
    val channelAddresses: List<String>
        get() = when (scheme) {
            OutputScheme.SINGLE -> listOf("Vibrate")
            OutputScheme.DUAL -> listOf("Vibrate1", "Vibrate2")
            OutputScheme.FLEXER_MPLY -> listOf("Mply slot 1", "Mply slot 2")
            null -> emptyList()
        }

    val controllable: Boolean
        get() = scheme != null &&
            (status == CompatibilityStatus.PROTOCOL_IMPLEMENTED || status == CompatibilityStatus.HARDWARE_VALIDATED)
}

/** The result of matching a DeviceType reply against the registry. */
sealed interface ModelMatch {
    data class Supported(val model: LovenseModel, val firmware: Int?) : ModelMatch

    /** A known model Velvet will not control. Nothing is sent to it. */
    data class NotControlled(val model: LovenseModel, val reason: String) : ModelMatch

    /** An identifier Velvet has no record of. Nothing is sent to it. */
    data class Unknown(val identifier: String) : ModelMatch
}

/**
 * Registry of Lovense models. Identification is ONLY by the device's own
 * DeviceType reply (exact, case-sensitive identifier); advertised names are
 * never used to decide what a device is, because names are not unique to a
 * model and can be changed.
 */
object LovenseModels {
    private const val EVIDENCE = "Identifier and commands from the Buttplug.io Lovense device configuration."

    val ALL: List<LovenseModel> = listOf(
        // ---- Controllable: protocol implemented, physical testing outstanding ----
        single("S", "Lovense Lush", listOf("Lush 2", "Lush 3", "Lush 4"), "One vibration motor. The Lush revisions report the same identifier; revision-specific behaviour has not been verified."),
        single("AN", "Lovense Lush Anal", notes = "One vibration motor."),
        single("Z", "Lovense Hush", listOf("Hush 2"), "One vibration motor. Hush 2 is believed to report the same identifier; not yet verified."),
        // Stop validated on a physical Edge 2 (checks A-D of docs/PHYSICAL_VALIDATION.md, 2026-12-07).
        dual("P", "Lovense Edge", listOf("Edge 2"), "Two independently addressed vibration motors (Vibrate1, Vibrate2). An Edge 2 reports this identifier, and its emergency stop was checked on the device (2026-12-07): both motors stopped within half a second at medium and maximum intensity and immediately after starting; a disconnection was reported honestly. The original Edge reports the same identifier and cannot be told apart. Which motor sits where, and music timing, have not been physically verified.", CompatibilityStatus.HARDWARE_VALIDATED),
        dual("J", "Lovense Dolce", notes = "Two independently addressed vibration motors (Vibrate1, Vibrate2); which motor sits where has not been physically verified."),
        single("EL", "Lovense Ridge", notes = "Vibration only. Ridge also rotates; Velvet never starts rotation."),
        single("X", "Lovense Ferri", notes = "One vibration motor."),
        LovenseModel(
            "EI", "Lovense Flexer", scheme = OutputScheme.FLEXER_MPLY,
            status = CompatibilityStatus.PROTOCOL_IMPLEMENTED, vibrationMotors = 2, minFirmware = 3,
            notes = "Two vibration motors, each with its own level, sent together in one Mply packet. Finger motion is never started. Requires firmware 3 or later. $EVIDENCE",
        ),
        single("L", "Lovense Ambi", notes = "One vibration motor."),
        single("W", "Lovense Domi", notes = "One vibration motor."),
        single("O", "Lovense Osci", notes = "One vibration motor."),
        single("V", "Lovense Mission", notes = "One vibration motor."),
        single("CA", "Lovense Mission 2", notes = "One vibration motor."),
        single("R", "Lovense Diamo", notes = "One vibration motor."),
        single("ED", "Lovense Gush", notes = "One vibration motor."),
        single("EZ", "Lovense Gush 2", notes = "One vibration motor."),
        single("T", "Lovense Calor", notes = "One vibration motor."),
        single("Q", "Lovense Tenera", notes = "One vibration motor."),
        single("SD", "Lovense Vulse", notes = "One vibration motor."),

        // ---- Under investigation: not controlled ----
        investigating(null, "Lovense Glint", "No published identifier or protocol record was found. Velvet will show the identifier it reports so it can be researched."),
        investigating(null, "Lovense Lush Mini", "No published identifier or protocol record was found. Velvet will show the identifier it reports so it can be researched."),
        investigating("A", "Lovense Nora", "Vibration with rotation (reports A or C). Not yet reviewed for Velvet."),
        investigating("CB", "Lovense Velvo", "Vibration with rotation. Not yet reviewed for Velvet."),
        investigating("N", "Lovense Gemini", "Two vibration motors. Not yet reviewed for Velvet."),
        investigating("EB", "Lovense Hyphy", "Two vibration motors. Not yet reviewed for Velvet."),
        investigating("OC", "Lovense Osci 3", "Two vibration motors; newer command format may apply. Not yet reviewed."),
        investigating("U", "Lovense Lapis", "Three vibration motors. Not yet reviewed for Velvet."),
        investigating("ZA", "Lovense Synth", "Not yet reviewed for Velvet."),

        // ---- Unsupported by design ----
        unsupported("B", "Lovense Max", "Has an air pump. Velvet does not control pumps."),
        unsupported("F", "Lovense Sex Machine", "Motorised thrusting hardware is outside Velvet's safety scope."),
        unsupported("FS", "Lovense Mini Sex Machine", "Motorised thrusting hardware is outside Velvet's safety scope."),
        unsupported("H", "Lovense Solace", "Motorised stroking hardware is outside Velvet's safety scope."),
        unsupported("BA", "Lovense Solace Pro", "Motorised stroking hardware is outside Velvet's safety scope."),
        unsupported("WD", "Lovense Spinel", "Motorised thrusting hardware is outside Velvet's safety scope."),
        unsupported("EA", "Lovense Gravity", "Motorised thrusting hardware is outside Velvet's safety scope."),
    )

    /** Extra identifiers for models that report more than one (Nora reports A or C). */
    private val ALIASES: Map<String, String> = mapOf("C" to "A")

    private val byIdentifier: Map<String, LovenseModel> =
        ALL.filter { it.identifier != null }.associateBy { it.identifier!! }

    fun match(type: LovenseProtocol.DeviceType): ModelMatch {
        val id = ALIASES[type.identifier] ?: type.identifier
        val model = byIdentifier[id] ?: return ModelMatch.Unknown(type.identifier)
        if (!model.controllable) {
            return ModelMatch.NotControlled(model, model.notes)
        }
        val min = model.minFirmware
        if (min != null && (type.firmware == null || type.firmware < min)) {
            return ModelMatch.NotControlled(
                model,
                "This ${model.name} reports firmware ${type.firmware ?: "unknown"}. Velvet needs firmware $min or later for this model.",
            )
        }
        return ModelMatch.Supported(model, type.firmware)
    }

    private fun single(id: String, name: String, also: List<String> = emptyList(), notes: String) =
        LovenseModel(id, name, also, OutputScheme.SINGLE, CompatibilityStatus.PROTOCOL_IMPLEMENTED, 1, "$notes $EVIDENCE")

    private fun dual(id: String, name: String, also: List<String> = emptyList(), notes: String, status: CompatibilityStatus = CompatibilityStatus.PROTOCOL_IMPLEMENTED) =
        LovenseModel(id, name, also, OutputScheme.DUAL, status, 2, "$notes $EVIDENCE")

    private fun investigating(id: String?, name: String, notes: String) =
        LovenseModel(id, name, scheme = null, status = CompatibilityStatus.UNDER_INVESTIGATION, vibrationMotors = 0, notes = notes)

    private fun unsupported(id: String, name: String, notes: String) =
        LovenseModel(id, name, scheme = null, status = CompatibilityStatus.UNSUPPORTED, vibrationMotors = 0, notes = notes)
}
