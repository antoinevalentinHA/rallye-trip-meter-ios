// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN
//
// Harnais de référence : exécute les classes Android d'origine, non modifiées, et
// écrit ce qu'elles décident. Il n'est jamais versé dans le dépôt Android.
// L'accès aux champs privés se fait par réflexion, précisément pour ne rien changer aux
// sources observées.

import fr.arsenal.rallyetripmeter.domain.calibration.CalibrationCoefficient
import fr.arsenal.rallyetripmeter.domain.diag.GpxTrackReader
import fr.arsenal.rallyetripmeter.domain.diag.GpxWriter
import fr.arsenal.rallyetripmeter.domain.diag.TickLogEntry
import fr.arsenal.rallyetripmeter.domain.diag.TickLogJsonl
import fr.arsenal.rallyetripmeter.domain.diag.TickLogMeta
import fr.arsenal.rallyetripmeter.domain.diag.TickLogSink
import fr.arsenal.rallyetripmeter.domain.distance.HaversineDistanceEngine
import fr.arsenal.rallyetripmeter.domain.geo.GeoPoint
import fr.arsenal.rallyetripmeter.domain.geo.LocationSample
import fr.arsenal.rallyetripmeter.domain.location.LocationEngine
import fr.arsenal.rallyetripmeter.domain.model.GpsStatus
import fr.arsenal.rallyetripmeter.domain.progress.FilterState
import fr.arsenal.rallyetripmeter.domain.progress.MachineState
import fr.arsenal.rallyetripmeter.runtime.TripRuntime
import fr.arsenal.rallyetripmeter.runtime.TripRuntimeEvent
import fr.arsenal.rallyetripmeter.ui.mapper.toTripDisplayState
import fr.arsenal.rallyetripmeter.domain.model.TripState
import java.io.File
import java.util.Locale
import kotlin.math.abs

private class ScriptedLocationEngine : LocationEngine {
    var sample: LocationSample? = null
    var status: GpsStatus = GpsStatus.Unavailable
    override fun getGpsStatus(): GpsStatus = status
    override fun getLastLocationSample(): LocationSample? = sample
}

private class CapturingSink : TickLogSink {
    var last: TickLogEntry? = null
    override fun logMeta(meta: TickLogMeta) = Unit
    override fun log(entry: TickLogEntry) { last = entry }
    override fun flush() = Unit
}

/** FNV-1a 64 bits, implémenté à l'identique côté Swift. */
private class Fnv {
    var value: Long = -3750763034362895579L
        private set
    fun add(text: String) { for (b in text.toByteArray(Charsets.UTF_8)) add(b.toInt()) }
    fun add(bits: Long) { for (shift in 0..56 step 8) add((bits ushr shift).toInt()) }
    private fun add(byte: Int) { value = (value xor (byte and 0xff).toLong()) * 1099511628211L }
}

/** Empreinte bit à bit d'un échantillon : prouve l'identité exacte de l'ancre. */
private fun fingerprint(sample: LocationSample?): String {
    if (sample == null) return "-"
    val hash = Fnv()
    hash.add(sample.point.latitude.toRawBits())
    hash.add(sample.point.longitude.toRawBits())
    hash.add(sample.point.timestampMillis ?: -1L)
    hash.add((sample.accuracyMeters ?: -1.0).toRawBits())
    hash.add((sample.speedMetersPerSecond ?: -1.0).toRawBits())
    return String.format(Locale.US, "%016x", hash.value)
}

private fun optional(text: String): Double? = if (text == "-") null else text.toDouble()

private val COMMANDS = mapOf(
    "MINUS_100" to TripRuntimeEvent.AdjustPartialMinus100,
    "MINUS_10" to TripRuntimeEvent.AdjustPartialMinus10,
    "PLUS_10" to TripRuntimeEvent.AdjustPartialPlus10,
    "PLUS_100" to TripRuntimeEvent.AdjustPartialPlus100,
    "RESET_PARTIAL" to TripRuntimeEvent.ResetPartial,
    "SESSION" to TripRuntimeEvent.SessionAction,
    "STOP" to TripRuntimeEvent.Stop,
    "RESET_TOTAL" to TripRuntimeEvent.ResetTotal,
    "NEW_RUN" to TripRuntimeEvent.NewRun,
)

private const val HEADER = "#event\tsession\ttotal\tpartial\tdelta\tverdict\tnew\tprev\tmachine" +
    "\tmoving\tstill\tanchor\tcenter\tdPartial\tdTotal\tdSpeed\tdAccuracy\tdGps\tdSession\tdAction\tdCal\ttrail"

/**
 * Règles d'état que l'application iOS ajoute autour du filtre Android : ruptures de
 * référence, et remise à zéro pendant la confirmation d'un départ (registre, D-13).
 */
private class IosRules(private val runtime: TripRuntime) {
    private val filterField = TripRuntime::class.java.getDeclaredField("filterState").apply { isAccessible = true }
    private val stateField = TripRuntime::class.java.getDeclaredField("state").apply { isAccessible = true }
    private var lastMeasured: LocationSample? = null
    private var partialBeforeReset = 0.0
    private var totalBeforeReset = 0.0

    private val filter get() = filterField.get(runtime) as FilterState

    fun breakReference(reason: String) {
        val machine = if (reason == "SESSION_START") MachineState.STATIONARY else filter.machineState
        filterField.set(runtime, FilterState(machineState = machine))
        lastMeasured = null
        partialBeforeReset = 0.0
        totalBeforeReset = 0.0
    }

    fun afterCommand(name: String) {
        val center = filter.stationaryCenter
        val last = lastMeasured
        val pending = if (filter.machineState == MachineState.STATIONARY && filter.movingStreak > 0 &&
            center != null && last != null
        ) HaversineDistanceEngine().computeDistanceMeters(center.point, last.point) else 0.0
        if (name == "RESET_PARTIAL") partialBeforeReset = pending
        if (name == "RESET_TOTAL") totalBeforeReset = pending
    }

    /** Renvoie la distance réellement ajoutée au total. */
    fun afterMeasure(sample: LocationSample, credited: Double): Double {
        lastMeasured = sample
        if (filter.movingStreak != 0) return credited
        val (partial, total) = minOf(partialBeforeReset, credited) to minOf(totalBeforeReset, credited)
        partialBeforeReset = 0.0
        totalBeforeReset = 0.0
        val state = runtime.state
        stateField.set(runtime, state.copy(
            partialDistanceMeters = maxOf(0.0, state.partialDistanceMeters - partial),
            totalDistanceMeters = maxOf(0.0, state.totalDistanceMeters - total)
        ))
        return credited - total
    }
}

/** @param decisions sort de chaque événement selon oracle_application.py, ou `null` pour Android seul. */
private fun trace(scenario: File, decisions: File?, output: File) {
    val expected = decisions?.readLines()?.map { it.split('\t') }
    val engine = ScriptedLocationEngine()
    val sink = CapturingSink()
    val runtime = TripRuntime(locationEngine = engine, tickLogSink = sink, nowMillis = { 0L })
    val filterField = TripRuntime::class.java.getDeclaredField("filterState").apply { isAccessible = true }
    val ios = IosRules(runtime)
    var calibration = CalibrationCoefficient.default()
    var stride = 1
    val trail = Fnv()
    val lines = scenario.readLines()
    val events = lines.filter { it.isNotEmpty() && !it.startsWith("#") }
    lines.firstOrNull { it.startsWith("#stride\t") }?.let { stride = it.substringAfter('\t').toInt() }

    output.bufferedWriter().use { out ->
        out.write(HEADER); out.write("\n")
        events.forEachIndexed { index, line ->
            val f = line.split('\t')
            sink.last = null
            var delta: Double? = null
            val (outcome, rupture) = expected?.get(index) ?: listOf("MEASURED", "-")
            if (rupture != "-" && f[0] != "C") ios.breakReference(rupture)
            if (expected != null && f[0] in listOf("S", "N") && outcome != "MEASURED") {
                // L'application iOS ne transmet rien au filtre.
            } else when (f[0]) {
                "S" -> {
                    engine.sample = LocationSample(
                        point = GeoPoint(
                            latitude = f[3].toDouble(),
                            longitude = f[4].toDouble(),
                            timestampMillis = if (f[2] == "-") null else f[2].toLong()
                        ),
                        accuracyMeters = optional(f[5]),
                        speedMetersPerSecond = optional(f[6])
                    )
                    engine.status = GpsStatus.valueOf(f[7])
                    runtime.onEvent(TripRuntimeEvent.ApplyLocationSample)
                    delta = sink.last?.deltaTotalMeters
                    if (expected != null) delta = ios.afterMeasure(engine.sample!!, delta!!)
                }
                "N" -> {
                    engine.sample = null
                    engine.status = GpsStatus.valueOf(f[2])
                    runtime.onEvent(TripRuntimeEvent.ApplyLocationSample)
                    delta = sink.last?.deltaTotalMeters
                }
                "C" -> {
                    runtime.onEvent(COMMANDS.getValue(f[1]))
                    if (rupture != "-") ios.breakReference(rupture)
                    else if (expected != null) ios.afterCommand(f[1])
                }
                "H" -> Unit // Android ne lit pas l'heure du téléphone pour mesurer.
                "K" -> calibration = calibration.adjustedBy(f[1].toInt())
                else -> error("Opération inconnue : $line")
            }
            val state = runtime.state
            val filter = filterField.get(runtime) as FilterState
            val tick = sink.last
            val display = state.toTripDisplayState(calibration)
            val decision = listOf(
                state.sessionState.name,
                tick?.verdict?.name ?: "-",
                filter.machineState.name,
                filter.movingStreak.toString(),
                filter.stationaryStreak.toString(),
                fingerprint(filter.anchor),
                fingerprint(filter.stationaryCenter),
            ).joinToString("|")
            trail.add(decision)
            if (index % stride == 0 || index == events.lastIndex) {
                // Vitesse, précision et statut de l'application iOS viennent d'un autre suivi.
                fun android(text: String?) = if (expected == null) text ?: "-" else "-"
                out.write(listOf(
                    index, state.sessionState.name,
                    state.totalDistanceMeters, state.partialDistanceMeters,
                    delta ?: "-", tick?.verdict?.name ?: "-",
                    tick?.sampleIsNew ?: "-", tick?.previousTimestampMillis ?: "-",
                    filter.machineState.name, filter.movingStreak, filter.stationaryStreak,
                    fingerprint(filter.anchor), fingerprint(filter.stationaryCenter),
                    display.partialDistanceText, display.totalDistanceText, android(display.speedText),
                    android(display.gpsAccuracyText), android(display.gpsStatusText), display.sessionStatusText,
                    display.sessionActionText,
                    if (display.isCalibrationActive) "CAL " + display.calibrationText else "-",
                    String.format(Locale.US, "%016x", trail.value)
                ).joinToString("\t"))
                out.write("\n")
            }
        }
    }
}

/** Écriture des nombres : JSONL (`toString`), GPX (`%.7f`), affichage. */
private fun numbers(input: File, output: File) {
    output.bufferedWriter().use { out ->
        out.write("#bits\ttoString\tfixed7\tkilometers\tspeed\taccuracy\n")
        input.forEachLine { line ->
            if (line.isEmpty() || line.startsWith("#")) return@forEachLine
            val value = Double.fromBits(line.toULong(16).toLong())
            val display = TripState(
                totalDistanceMeters = value, accuracyMeters = value, speedMetersPerSecond = value
            ).toTripDisplayState()
            out.write(listOf(
                line, value.toString(), String.format(Locale.US, "%.7f", value),
                display.totalDistanceText, display.speedText, display.gpsAccuracyText
            ).joinToString("\t"))
            out.write("\n")
        }
    }
}

private fun digest(text: String): String =
    String.format(Locale.US, "%016x", Fnv().apply { add(text) }.value)

/** Décode chaque journal avec le codec Android, le réencode, en dérive le GPX. */
private fun codec(directory: File, output: File) {
    output.bufferedWriter().use { out ->
        out.write("#file\tticks\tjsonl_fnv1a\tgpx_fnv1a\tgpx_points\tgpx_duration_ms\n")
        for (file in directory.listFiles { f -> f.name.endsWith(".jsonl") }!!.sortedBy { it.name }) {
            val lines = file.readLines().filter { it.isNotBlank() }
            val meta = TickLogJsonl.encodeMeta(TickLogJsonl.parseMeta(lines.first()))
            val entries = lines.drop(1).map { TickLogJsonl.parseEntry(it) }
            val encoded = (listOf(meta) + entries.map { TickLogJsonl.encodeEntry(it) })
                .joinToString("") { it + "\n" }
            val gpx = GpxWriter.toGpx(entries, trackName = file.nameWithoutExtension)!!
            val track = GpxTrackReader.parse(gpx)
            out.write(listOf(
                file.name, entries.size, digest(encoded), digest(gpx), track.pointCount, track.durationMillis
            ).joinToString("\t"))
            out.write("\n")
        }
    }
}

/** Relit avec les lecteurs Android des fichiers produits par l'application iOS. */
/** Relit les fichiers écrits par iOS et vérifie qu'ils portent le total attendu. */
private fun accept(directory: File, golden: File) {
    val logs = directory.listFiles { f -> f.extension == "jsonl" }!!.sortedBy { it.name }
    require(logs.size == 3) { "${logs.size} journaux iOS dans $directory, 3 attendus" }
    for (log in logs) {
        val lines = log.readLines().filter { it.isNotBlank() }
        val scenario = TickLogJsonl.parseMeta(lines.first()).commitHash.substringAfter('"').substringBefore('"')
        val entries = lines.drop(1).map { TickLogJsonl.parseEntry(it) }
        val expected = File(golden, "$scenario.tsv").readLines().last { !it.startsWith("#") }.split('\t')[2].toDouble()
        require(abs(entries.last().totalMeters - expected) < 1e-9) {
            "$scenario : ${entries.last().totalMeters} m dans le journal iOS, $expected m attendus"
        }
        val track = GpxTrackReader.parse(File(directory, "${log.nameWithoutExtension}.gpx").readText())
        require(track.pointCount == entries.count { it.latitude != null }) { "$scenario : ${track.pointCount} points GPX" }
        println("$scenario : ${entries.size} ticks et ${track.pointCount} points relus par le code Android, total $expected m")
    }
}

fun main(args: Array<String>) {
    when (args[0]) {
        "trace" -> {
            val output = File(args[2]).apply { mkdirs() }
            for (file in File(args[1]).listFiles { f -> f.extension == "tsv" }!!.sortedBy { it.name }) {
                trace(file, null, File(output, file.name))
            }
        }
        "application" -> {
            val output = File(args[3]).apply { mkdirs() }
            for (decisions in File(args[2]).listFiles { f -> f.extension == "tsv" }!!.sortedBy { it.name }) {
                trace(File(args[1], decisions.name), decisions, File(output, decisions.name))
            }
        }
        "numbers" -> numbers(File(args[1]), File(args[2]))
        "codec" -> codec(File(args[1]), File(args[2]))
        "accept" -> accept(File(args[1]), File(args[2]))
        else -> error("Mode inconnu : ${args[0]}")
    }
}
