package app.velvet.core

/** What a device command is for. */
enum class CommandKind { OUTPUT, STOP, QUERY }

/**
 * How far a command got. Each stage is separate evidence: a command that was
 * [WRITTEN] reached Android's Bluetooth stack, [ACKNOWLEDGED] means the device
 * answered it. Neither proves what the hardware physically did.
 */
enum class CommandStage {
    /** Handed to the radio. */
    SENT,

    /** Android reported the write as done. */
    WRITTEN,

    /** The device answered it. */
    ACKNOWLEDGED,

    /** Written, but no answer came in time. */
    NO_REPLY,

    /** The write could not be started or was not completed. */
    FAILED,

    /** Abandoned in favour of a stop. */
    DROPPED,
}

data class CommandEvent(val atMs: Long, val stage: CommandStage, val kind: CommandKind, val text: String)

/** One step of the emergency-stop lifecycle. */
data class StopEvent(val atMs: Long, val text: String)

/** One tick of generated output: what the pattern asked for and what safety allowed. */
data class OutputSample(
    val atMs: Long,
    /** Pattern request per channel, 0..100, before caps and smoothing. */
    val requested: List<Int>,
    /** Final frame per channel, 0..100 of the device range, after every safety clamp. */
    val output: List<Int>,
)

/**
 * Fixed-size ring buffer. Diagnostics never grow without bound, whatever
 * runs for however long.
 */
class Ring<T>(private val capacity: Int) {
    private val items = ArrayDeque<T>(capacity)

    /** Items ever added, including those since dropped. */
    var total: Long = 0
        private set

    fun add(item: T) {
        if (items.size == capacity) items.removeFirst()
        items.addLast(item)
        total++
    }

    fun toList(): List<T> = items.toList()

    fun clear() = items.clear()

    val size: Int get() = items.size
}

/**
 * Runtime evidence for the developer diagnostics centre. Lives on the core
 * thread. Bounded: at most a few hundred entries of each kind, so a long
 * session costs a fixed, small amount of memory. Holds no names, addresses,
 * recordings or other personal data.
 */
class DiagnosticsRecorder(private val clock: () -> Long) {
    val commands = Ring<CommandEvent>(MAX_COMMANDS)
    val outputs = Ring<OutputSample>(MAX_OUTPUTS)
    val stops = Ring<StopEvent>(MAX_STOP_EVENTS)
    val transitions = Ring<StopEvent>(MAX_TRANSITIONS)
    val errors = Ring<StopEvent>(MAX_ERRORS)

    /** Counts by stage and kind, never trimmed. */
    private val counts = HashMap<String, Long>()

    fun onCommand(event: CommandEvent) {
        commands.add(event)
        val key = "${event.kind.name}.${event.stage.name}"
        counts[key] = (counts[key] ?: 0) + 1
    }

    fun count(kind: CommandKind, stage: CommandStage): Long = counts["${kind.name}.${stage.name}"] ?: 0

    fun onOutput(sample: OutputSample) = outputs.add(sample)

    fun stopEvent(text: String) = stops.add(StopEvent(clock(), text))

    fun transition(text: String) = transitions.add(StopEvent(clock(), text))

    fun error(text: String) = errors.add(StopEvent(clock(), text))

    companion object {
        const val MAX_COMMANDS = 300
        const val MAX_OUTPUTS = 480
        const val MAX_STOP_EVENTS = 80
        const val MAX_TRANSITIONS = 60
        const val MAX_ERRORS = 40
    }
}
