package app.velvet.platform

import app.velvet.core.ChannelRecord
import app.velvet.core.SessionRecord
import app.velvet.core.StopConfirmation
import app.velvet.core.StopReason
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** The outbox record format read by the Dart archive (lib/storage/outbox_ingestor.dart). */
class SessionCodecRecordTest {
    private fun record(channels: List<ChannelRecord>) = SessionRecord(
        sessionId = "s-1",
        sessionName = "Edge #1",
        startedAtWallMs = 1L,
        durationMs = 3_000L,
        durationApproximate = false,
        stopReason = StopReason.EMERGENCY_STOP,
        stopConfirmation = StopConfirmation.ACKNOWLEDGED,
        spec = null,
        deviceModel = "Lovense Edge",
        peakPercent = 60,
        averagePercent = 35,
        samples = listOf(10, 60, 40),
        sampleIntervalMs = 1_000L,
        channels = channels,
    )

    @Test fun `a dual-motor record carries each motor`() {
        val json = JSONObject(
            SessionCodec.recordToJson(
                record(
                    listOf(
                        ChannelRecord("Motor 1", 60, 30, listOf(10, 60, 20)),
                        ChannelRecord("Motor 2", 40, 25, listOf(5, 30, 40)),
                    ),
                ),
            ),
        )
        assertEquals(SessionCodec.RECORD_SCHEMA, json.getInt("schema"))
        val channels = json.getJSONArray("channels")
        assertEquals(2, channels.length())
        val second = channels.getJSONObject(1)
        assertEquals("Motor 2", second.getString("label"))
        assertEquals(40, second.getInt("peakPercent"))
        assertEquals(25, second.getInt("averagePercent"))
        assertEquals(listOf(5, 30, 40), List(3) { second.getJSONArray("samples").getInt(it) })
    }

    @Test fun `a single-motor record is unchanged from 1_2`() {
        val json = JSONObject(SessionCodec.recordToJson(record(emptyList())))
        assertFalse(json.has("channels"))
        assertEquals(
            setOf(
                "schema", "sessionId", "sessionName", "startedAtWallMs", "durationMs", "durationApproximate",
                "stopReason", "stopConfirmation", "spec", "deviceModel", "peakPercent", "averagePercent",
                "samples", "sampleIntervalMs",
            ),
            json.keys().asSequence().toSet(),
        )
    }
}
