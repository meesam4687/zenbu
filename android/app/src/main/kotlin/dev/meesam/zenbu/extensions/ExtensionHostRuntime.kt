package dev.meesam.zenbu.extensions

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import androidx.preference.CheckBoxPreference
import androidx.preference.EditTextPreference
import androidx.preference.ListPreference
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.PreferenceGroup
import androidx.preference.PreferenceManager
import androidx.preference.SwitchPreferenceCompat
import dalvik.system.PathClassLoader
import eu.kanade.tachiyomi.animesource.AnimeCatalogueSource
import eu.kanade.tachiyomi.animesource.AnimeSource
import eu.kanade.tachiyomi.animesource.AnimeSourceFactory
import eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource
import eu.kanade.tachiyomi.animesource.model.AnimeFilter
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.animesource.model.FetchType
import eu.kanade.tachiyomi.animesource.model.HttpServer
import eu.kanade.tachiyomi.animesource.model.SAnime
import eu.kanade.tachiyomi.animesource.model.SEpisode
import eu.kanade.tachiyomi.animesource.model.Video
import eu.kanade.tachiyomi.animesource.online.AnimeHttpSource
import eu.kanade.tachiyomi.network.JavaScriptEngine
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.SourceFactory
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.protobuf.ProtoBuf
import okhttp3.Headers
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.InjektModule
import uy.kohesive.injekt.api.InjektRegistrar
import uy.kohesive.injekt.api.addSingleton
import uy.kohesive.injekt.api.addSingletonFactory
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

object ExtensionHostRuntime {

    private const val FEATURE_MANGA = "tachiyomi.extension"
    private const val FEATURE_ANIME = "tachiyomi.animeextension"
    private const val META_MANGA_CLASS = "tachiyomi.extension.class"
    private const val META_ANIME_CLASS = "tachiyomi.animeextension.class"
    private const val PRIVATE_EXT = "ext"

    @Volatile
    private var initialized = false

    private data class LoadedPackage(
        val pkgName: String,
        val ecosystem: String,
        val mangaSources: List<Source>,
        val animeSources: List<AnimeSource>,
        val httpServers: List<HttpServer>,
    )

    private val loadedPackages = ConcurrentHashMap<String, LoadedPackage>()

    @OptIn(ExperimentalSerializationApi::class)
    fun ensureInitialized(application: Application) {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            Injekt.importModule(
                object : InjektModule {
                    override fun InjektRegistrar.registerInjectables() {
                        addSingleton(application)
                        addSingleton<Context>(application)
                        addSingletonFactory { NetworkHelper(application) }
                        addSingletonFactory {
                            Json {
                                ignoreUnknownKeys = true
                                explicitNulls = false
                                coerceInputValues = true
                                isLenient = true
                            }
                        }
                        addSingletonFactory { ProtoBuf {} }
                        addSingletonFactory { JavaScriptEngine(application) }
                    }
                },
            )
            initialized = true
        }
    }

    private fun getExtsDir(context: Context): File =
        File(context.filesDir, "exts").apply { if (!exists()) mkdirs() }

    @Suppress("DEPRECATION")
    private val packageFlags: Int = PackageManager.GET_CONFIGURATIONS or PackageManager.GET_META_DATA

    private fun getPackageInfo(context: Context, pkgName: String): PackageInfo? {
        val privateFile = File(getExtsDir(context), "$pkgName.$PRIVATE_EXT")
        if (privateFile.isFile) {
            if (privateFile.canWrite()) privateFile.setReadOnly()
            val pkg = context.packageManager.getPackageArchiveInfo(privateFile.absolutePath, packageFlags)
            if (pkg != null) {
                pkg.applicationInfo?.fixBasePaths(privateFile.absolutePath)
                return pkg
            }
        }
        return try {
            context.packageManager.getPackageInfo(pkgName, packageFlags)
        } catch (_: PackageManager.NameNotFoundException) {
            null
        }
    }

    private fun ApplicationInfo.fixBasePaths(apkPath: String) {
        if (sourceDir == null) sourceDir = apkPath
        if (publicSourceDir == null) publicSourceDir = apkPath
    }

    private fun detectEcosystem(pkgInfo: PackageInfo): String? {
        val features = pkgInfo.reqFeatures.orEmpty().mapNotNull { it.name }
        if (FEATURE_ANIME in features) return "aniyomi"
        if (FEATURE_MANGA in features) return "mihon"
        val meta = pkgInfo.applicationInfo?.metaData
        if (meta?.containsKey(META_ANIME_CLASS) == true) return "aniyomi"
        if (meta?.containsKey(META_MANGA_CLASS) == true) return "mihon"
        return null
    }

    fun installApk(context: Context, expectedPkgName: String?, apkFilePath: String): Map<String, Any?> {
        val srcFile = File(apkFilePath)
        require(srcFile.isFile) { "APK file does not exist: $apkFilePath" }

        val pkgInfo = context.packageManager.getPackageArchiveInfo(srcFile.absolutePath, packageFlags)
            ?: throw IllegalArgumentException("Invalid Android extension APK")
        pkgInfo.applicationInfo?.fixBasePaths(srcFile.absolutePath)

        val ecosystem = detectEcosystem(pkgInfo)
            ?: throw IllegalArgumentException("APK is not a valid Mihon or Aniyomi extension")

        val actualPkg = pkgInfo.packageName ?: expectedPkgName.orEmpty()
        require(actualPkg.isNotBlank()) { "Missing packageName in APK" }

        val target = File(getExtsDir(context), "$actualPkg.$PRIVATE_EXT")
        val staged = File(target.parentFile, "${target.name}.part")
        try {
            if (target.exists() && !target.canWrite()) target.setWritable(true)
            srcFile.copyTo(staged, overwrite = true)
            staged.setReadOnly()
            if (target.exists()) target.delete()
            if (!staged.renameTo(target)) {
                throw IOException("Failed to move extension file into place")
            }
            target.setReadOnly()
        } finally {
            staged.delete()
        }

        unloadPackage(actualPkg)
        val loaded = loadPackage(context, actualPkg)
        val sourcesList = when (loaded.ecosystem) {
            "aniyomi" -> loaded.animeSources.map {
                mapOf(
                    "id" to it.id.toString(),
                    "name" to it.name,
                    "lang" to it.lang,
                    "baseUrl" to ((it as? AnimeHttpSource)?.baseUrl ?: ""),
                    "supportsLatest" to it.supportsLatest,
                )
            }
            else -> loaded.mangaSources.map {
                mapOf(
                    "id" to it.id.toString(),
                    "name" to it.name,
                    "lang" to it.lang,
                    "baseUrl" to ((it as? HttpSource)?.baseUrl ?: ""),
                    "supportsLatest" to it.supportsLatest,
                )
            }
        }
        return mapOf(
            "pkgName" to actualPkg,
            "ecosystem" to ecosystem,
            "version" to (pkgInfo.versionName ?: ""),
            "sources" to sourcesList,
        )
    }

    fun uninstallApk(context: Context, pkgName: String) {
        unloadPackage(pkgName)
        val file = File(getExtsDir(context), "$pkgName.$PRIVATE_EXT")
        if (file.exists()) {
            file.setWritable(true)
            file.delete()
        }
    }

    private fun unloadPackage(pkgName: String) {
        loadedPackages.remove(pkgName)?.httpServers?.forEach { server ->
            runCatching { if (server.isRunning()) server.stop() }
        }
    }

    private fun loadPackage(context: Context, pkgName: String): LoadedPackage {
        loadedPackages[pkgName]?.let { return it }

        synchronized(loadedPackages) {
            loadedPackages[pkgName]?.let { return it }

            val pkgInfo = getPackageInfo(context, pkgName)
                ?: throw IllegalStateException("Extension APK not installed: $pkgName")
            val appInfo = pkgInfo.applicationInfo
                ?: throw IllegalStateException("Missing ApplicationInfo for $pkgName")
            val meta = appInfo.metaData
                ?: throw IllegalStateException("Missing metaData for $pkgName")
            val ecosystem = detectEcosystem(pkgInfo)
                ?: throw IllegalStateException("Unknown extension type for $pkgName")

            val sourceDir = appInfo.sourceDir
                ?: throw IllegalStateException("Missing sourceDir for $pkgName")

            val rawClasses = if (ecosystem == "aniyomi") {
                meta.getString(META_ANIME_CLASS)
            } else {
                meta.getString(META_MANGA_CLASS)
            } ?: throw IllegalStateException("Missing extension class metadata in $pkgName")

            val childFirstLoader = ChildFirstPathClassLoader(sourceDir, null, context.classLoader)
            val mangaSources = mutableListOf<Source>()
            val animeSources = mutableListOf<AnimeSource>()
            val httpServers = mutableListOf<HttpServer>()

            rawClasses.split(";").forEach { raw ->
                val trimmed = raw.trim()
                if (trimmed.isEmpty()) return@forEach
                val fqcn = if (trimmed.startsWith(".")) "$pkgName$trimmed" else trimmed

                val instance = try {
                    Class.forName(fqcn, false, childFirstLoader).getDeclaredConstructor().newInstance()
                } catch (_: LinkageError) {
                    val fallback = PathClassLoader(sourceDir, null, context.classLoader)
                    Class.forName(fqcn, false, fallback).getDeclaredConstructor().newInstance()
                }

                when (instance) {
                    is Source -> mangaSources.add(instance)
                    is SourceFactory -> mangaSources.addAll(instance.createSources())
                    is AnimeSource -> animeSources.add(instance)
                    is AnimeSourceFactory -> animeSources.addAll(instance.createSources())
                    else -> throw IllegalStateException("Unsupported source class: ${instance.javaClass.name}")
                }
            }

            animeSources.forEach { src ->
                if (src is AnimeHttpSource) {
                    runCatching { src.createHttpServer() }.getOrNull()?.let { server ->
                        if (!server.isRunning()) server.start()
                        httpServers.add(server)
                    }
                }
            }

            val loaded = LoadedPackage(
                pkgName = pkgName,
                ecosystem = ecosystem,
                mangaSources = mangaSources,
                animeSources = animeSources,
                httpServers = httpServers,
            )
            loadedPackages[pkgName] = loaded
            return loaded
        }
    }

    private fun resolveMangaSource(context: Context, pkgName: String, sourceId: Long?): Source {
        val loaded = loadPackage(context, pkgName)
        val list = loaded.mangaSources
        require(list.isNotEmpty()) { "No manga sources found in $pkgName" }
        return if (sourceId != null && sourceId != 0L) {
            list.firstOrNull { it.id == sourceId }
                ?: list.firstOrNull { it.lang == "en" }
                ?: list.first()
        } else {
            list.firstOrNull { it.lang == "en" } ?: list.first()
        }
    }

    private fun resolveAnimeSource(context: Context, pkgName: String, sourceId: Long?): AnimeSource {
        val loaded = loadPackage(context, pkgName)
        val list = loaded.animeSources
        require(list.isNotEmpty()) { "No anime sources found in $pkgName" }
        return if (sourceId != null && sourceId != 0L) {
            list.firstOrNull { it.id == sourceId }
                ?: list.firstOrNull { it.lang == "en" }
                ?: list.first()
        } else {
            list.firstOrNull { it.lang == "en" } ?: list.first()
        }
    }

    private fun syncPreferences(context: Context, sourceId: Long, prefsMap: Map<String, Any?>?) {
        if (prefsMap.isNullOrEmpty()) return
        val sp: SharedPreferences = context.getSharedPreferences("source_$sourceId", Context.MODE_PRIVATE)
        val editor = sp.edit()
        prefsMap.forEach { (key, value) ->
            if (key.startsWith("_")) return@forEach
            when (value) {
                is Boolean -> editor.putBoolean(key, value)
                is Int -> editor.putInt(key, value)
                is Long -> editor.putLong(key, value)
                is Double -> editor.putFloat(key, value.toFloat())
                is String -> editor.putString(key, value)
                is List<*> -> editor.putStringSet(key, value.mapNotNull { it?.toString() }.toSet())
            }
        }
        editor.apply()
    }

    private fun headersToMap(headers: Headers?): Map<String, String> {
        if (headers == null) return emptyMap()
        val map = LinkedHashMap<String, String>()
        for (i in 0 until headers.size) {
            map[headers.name(i)] = headers.value(i)
        }
        return map
    }

    private fun mapMangaStatus(status: Int): Int = when (status) {
        SManga.ONGOING -> 0
        SManga.COMPLETED -> 1
        SManga.ON_HIATUS -> 2
        SManga.CANCELLED -> 3
        SManga.PUBLISHING_FINISHED -> 4
        else -> 5
    }

    private fun mapAnimeStatus(status: Int): Int = when (status) {
        SAnime.ONGOING -> 0
        SAnime.COMPLETED -> 1
        SAnime.ON_HIATUS -> 2
        SAnime.CANCELLED -> 3
        SAnime.PUBLISHING_FINISHED -> 4
        else -> 5
    }

    private fun sMangaToMap(m: SManga): Map<String, Any?> = mapOf(
        "name" to m.title,
        "link" to m.url,
        "imageUrl" to m.thumbnail_url,
        "description" to m.description,
        "author" to m.author,
        "artist" to m.artist,
        "status" to mapMangaStatus(m.status),
        "genre" to (m.genres.ifEmpty { m.genre?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList() }),
    )

    private fun sAnimeToMap(a: SAnime): Map<String, Any?> = mapOf(
        "name" to a.title,
        "link" to a.url,
        "imageUrl" to a.thumbnail_url,
        "description" to a.description,
        "author" to a.author,
        "artist" to a.artist,
        "status" to mapAnimeStatus(a.status),
        "genre" to (a.getGenres() ?: emptyList()),
    )

    fun getMeta(context: Context, pkgName: String, sourceId: Long?): Map<String, Any?> {
        val loaded = loadPackage(context, pkgName)
        return if (loaded.ecosystem == "aniyomi") {
            val src = resolveAnimeSource(context, pkgName, sourceId)
            mapOf(
                "id" to src.id.toString(),
                "baseUrl" to ((src as? AnimeHttpSource)?.baseUrl ?: ""),
                "supportsLatest" to src.supportsLatest,
                "headers" to headersToMap((src as? AnimeHttpSource)?.headers),
            )
        } else {
            val src = resolveMangaSource(context, pkgName, sourceId)
            mapOf(
                "id" to src.id.toString(),
                "baseUrl" to ((src as? HttpSource)?.baseUrl ?: ""),
                "supportsLatest" to src.supportsLatest,
                "headers" to headersToMap((src as? HttpSource)?.headers),
            )
        }
    }

    suspend fun getPopular(
        context: Context,
        pkgName: String,
        ecosystemHint: String,
        sourceId: Long?,
        page: Int,
        prefs: Map<String, Any?>?,
    ): Map<String, Any?> {
        val loaded = loadPackage(context, pkgName)
        return if (loaded.ecosystem == "aniyomi" || ecosystemHint == "aniyomi") {
            val src = resolveAnimeSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val res = src.getPopularAnime(page)
            mapOf(
                "list" to res.animes.map(::sAnimeToMap),
                "hasNextPage" to res.hasNextPage,
            )
        } else {
            val src = resolveMangaSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val res = src.getPopularManga(page)
            mapOf(
                "list" to res.mangas.map(::sMangaToMap),
                "hasNextPage" to res.hasNextPage,
            )
        }
    }

    suspend fun getLatestUpdates(
        context: Context,
        pkgName: String,
        ecosystemHint: String,
        sourceId: Long?,
        page: Int,
        prefs: Map<String, Any?>?,
    ): Map<String, Any?> {
        val loaded = loadPackage(context, pkgName)
        return if (loaded.ecosystem == "aniyomi" || ecosystemHint == "aniyomi") {
            val src = resolveAnimeSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val res = src.getLatestUpdates(page)
            mapOf(
                "list" to res.animes.map(::sAnimeToMap),
                "hasNextPage" to res.hasNextPage,
            )
        } else {
            val src = resolveMangaSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val res = src.getLatestUpdates(page)
            mapOf(
                "list" to res.mangas.map(::sMangaToMap),
                "hasNextPage" to res.hasNextPage,
            )
        }
    }

    suspend fun search(
        context: Context,
        pkgName: String,
        ecosystemHint: String,
        sourceId: Long?,
        query: String,
        page: Int,
        filtersRaw: List<Map<String, Any?>>?,
        prefs: Map<String, Any?>?,
    ): Map<String, Any?> {
        val loaded = loadPackage(context, pkgName)
        return if (loaded.ecosystem == "aniyomi" || ecosystemHint == "aniyomi") {
            val src = resolveAnimeSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val filterList = src.getFilterList()
            applyAnimeFilters(filterList, filtersRaw)
            val res = src.getSearchAnime(page, query, filterList)
            mapOf(
                "list" to res.animes.map(::sAnimeToMap),
                "hasNextPage" to res.hasNextPage,
            )
        } else {
            val src = resolveMangaSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val filterList = src.getFilterList()
            applyMangaFilters(filterList, filtersRaw)
            val res = src.getSearchManga(page, query, filterList)
            mapOf(
                "list" to res.mangas.map(::sMangaToMap),
                "hasNextPage" to res.hasNextPage,
            )
        }
    }

    suspend fun getDetail(
        context: Context,
        pkgName: String,
        ecosystemHint: String,
        sourceId: Long?,
        url: String,
        prefs: Map<String, Any?>?,
    ): Map<String, Any?> {
        val loaded = loadPackage(context, pkgName)
        return if (loaded.ecosystem == "aniyomi" || ecosystemHint == "aniyomi") {
            val src = resolveAnimeSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val input = SAnime.create().apply { this.url = url }
            val detail = try {
                src.getAnimeEpisodeUpdate(input, emptyList(), fetchDetails = true, fetchEpisodes = false).anime
            } catch (_: AbstractMethodError) {
                runCatching { src.getAnimeDetails(input) }.getOrDefault(input)
            } catch (_: UnsupportedOperationException) {
                runCatching { src.getAnimeDetails(input) }.getOrDefault(input)
            } catch (_: Throwable) {
                input
            }.apply {
                if (this.url.isBlank()) this.url = url
            }
            val episodes = if (detail.fetch_type == FetchType.Seasons) {
                val seasons = try {
                    src.getAnimeSeasonUpdate(detail, emptyList(), fetchDetails = false, fetchSeasons = true).seasons
                } catch (_: AbstractMethodError) {
                    runCatching { src.getSeasonList(detail) }.getOrDefault(emptyList())
                } catch (_: UnsupportedOperationException) {
                    runCatching { src.getSeasonList(detail) }.getOrDefault(emptyList())
                } catch (_: Throwable) {
                    emptyList()
                }
                seasons.flatMap { season ->
                    if (season.url.isBlank()) season.url = detail.url
                    try {
                        src.getAnimeEpisodeUpdate(season, emptyList(), fetchDetails = false, fetchEpisodes = true).episodes
                    } catch (_: AbstractMethodError) {
                        runCatching { src.getEpisodeList(season) }.getOrDefault(emptyList())
                    } catch (_: UnsupportedOperationException) {
                        runCatching { src.getEpisodeList(season) }.getOrDefault(emptyList())
                    } catch (_: Throwable) {
                        emptyList()
                    }
                }
            } else {
                try {
                    src.getAnimeEpisodeUpdate(detail, emptyList(), fetchDetails = false, fetchEpisodes = true).episodes
                } catch (_: AbstractMethodError) {
                    src.getEpisodeList(detail)
                } catch (_: UnsupportedOperationException) {
                    src.getEpisodeList(detail)
                }
            }

            val base = sAnimeToMap(detail).toMutableMap()
            base["link"] = detail.url.ifBlank { url }
            base["chapters"] = episodes.map { ep ->
                mapOf(
                    "name" to ep.name,
                    "url" to ep.url,
                    "dateUpload" to if (ep.date_upload > 0L) ep.date_upload.toString() else null,
                    "scanlator" to ep.scanlator,
                    "isFiller" to ep.fillermark,
                    "thumbnailUrl" to ep.preview_url,
                    "description" to ep.summary,
                )
            }
            base
        } else {
            val src = resolveMangaSource(context, pkgName, sourceId)
            syncPreferences(context, src.id, prefs)
            val input = SManga.create().apply { this.url = url }
            val update = src.getMangaUpdate(input, emptyList(), fetchDetails = true, fetchChapters = true)
            val detail = runCatching { update.manga() }.getOrDefault(input).apply {
                if (this.url.isBlank()) this.url = url
            }
            val chapters = runCatching { update.chapters() }.getOrDefault(emptyList())

            val base = sMangaToMap(detail).toMutableMap()
            base["link"] = detail.url.ifBlank { url }
            base["chapters"] = chapters.map { ch ->
                mapOf(
                    "name" to ch.name,
                    "url" to ch.url,
                    "dateUpload" to if (ch.date_upload > 0L) ch.date_upload.toString() else null,
                    "scanlator" to (ch.scanlator ?: ch.scanlators.joinToString().ifEmpty { null }),
                    "isFiller" to false,
                    "thumbnailUrl" to ch.thumbnail?.url,
                )
            }
            base
        }
    }

    suspend fun getPageList(
        context: Context,
        pkgName: String,
        sourceId: Long?,
        url: String,
        prefs: Map<String, Any?>?,
    ): List<Map<String, Any?>> {
        val src = resolveMangaSource(context, pkgName, sourceId)
        syncPreferences(context, src.id, prefs)
        val chapter = SChapter.create().apply { this.url = url }
        val pages = src.getPageList(chapter)
        val defaultHeaders = headersToMap((src as? HttpSource)?.headers)

        return pages.mapNotNull { page ->
            val resolvedUrl = if (!page.imageUrl.isNullOrBlank()) {
                page.imageUrl!!
            } else if (src is HttpSource && page.url.isNotBlank()) {
                runCatching { src.getImageUrl(page) }.getOrNull() ?: page.url
            } else {
                page.url
            }
            if (resolvedUrl.isBlank()) {
                null
            } else {
                mapOf(
                    "url" to resolvedUrl,
                    "headers" to defaultHeaders,
                )
            }
        }
    }

    suspend fun getVideoList(
        context: Context,
        pkgName: String,
        sourceId: Long?,
        url: String,
        prefs: Map<String, Any?>?,
    ): List<Map<String, Any?>> {
        val loaded = loadPackage(context, pkgName)
        val src = resolveAnimeSource(context, pkgName, sourceId)
        syncPreferences(context, src.id, prefs)
        val ep = SEpisode.create().apply { this.url = url }

        val rawVideos: List<Video> = run {
            val hosters = runCatching { src.getHosterList(ep) }.getOrNull()
            if (!hosters.isNullOrEmpty()) {
                hosters.flatMap { hoster ->
                    val list = hoster.videoList ?: runCatching { src.getVideoList(hoster) }.getOrDefault(emptyList())
                    list.mapNotNull { v ->
                        if (src is AnimeHttpSource && (!v.initialized || v.videoUrl.isBlank() || v.videoUrl == "null")) {
                            runCatching { src.resolveVideo(v) }.getOrNull() ?: v
                        } else {
                            v
                        }
                    }
                }
            } else {
                @Suppress("DEPRECATION")
                src.getVideoList(ep)
            }
        }

        val httpServer = loaded.httpServers.firstOrNull()
        val sourceHeaders = headersToMap((src as? AnimeHttpSource)?.headers)

        return rawVideos.mapNotNull { video ->
            var v = video
            if ((v.videoUrl.isBlank() || v.videoUrl == "null") && src is AnimeHttpSource) {
                v = runCatching { src.resolveVideo(v) }.getOrNull() ?: v
                if (v.videoUrl.isBlank() || v.videoUrl == "null") {
                    val fetchedUrl = runCatching { src.getVideoUrl(v) }.getOrNull()
                    if (!fetchedUrl.isNullOrBlank()) {
                        v = v.copy(videoUrl = fetchedUrl)
                    }
                }
            }
            if (v.usesHttpServer() && httpServer != null) {
                if (!httpServer.isRunning()) httpServer.start()
                v = v.copyHttpServer(httpServer.listeningPort)
            }
            if (v.videoUrl.isBlank() || v.videoUrl == "null") {
                return@mapNotNull null
            }

            val mergedHeaders = LinkedHashMap<String, String>(sourceHeaders).apply {
                v.headers?.let { putAll(headersToMap(it)) }
            }

            mapOf(
                "url" to v.videoUrl,
                "quality" to v.videoTitle.ifBlank { "Auto" },
                "originalUrl" to v.url.ifBlank { v.videoUrl },
                "headers" to mergedHeaders,
                "subtitles" to v.subtitleTracks.map { mapOf("file" to it.url, "label" to it.lang) },
                "audios" to v.audioTracks.map { mapOf("file" to it.url, "label" to it.lang) },
            )
        }
    }

    fun getFilterList(
        context: Context,
        pkgName: String,
        ecosystemHint: String,
        sourceId: Long?,
    ): Map<String, Any?> {
        val loaded = loadPackage(context, pkgName)
        return if (loaded.ecosystem == "aniyomi" || ecosystemHint == "aniyomi") {
            val src = resolveAnimeSource(context, pkgName, sourceId)
            mapOf("filters" to animeFiltersToJson(src.getFilterList()))
        } else {
            val src = resolveMangaSource(context, pkgName, sourceId)
            mapOf("filters" to mangaFiltersToJson(src.getFilterList()))
        }
    }

    suspend fun getSourcePreferences(
        activity: Activity,
        pkgName: String,
        ecosystemHint: String,
        sourceId: Long?,
        prefs: Map<String, Any?>?,
    ): List<Map<String, Any?>> {
        val loaded = loadPackage(activity, pkgName)
        val isAnime = loaded.ecosystem == "aniyomi" || ecosystemHint == "aniyomi"
        val resolvedId: Long
        val setup: (androidx.preference.PreferenceScreen) -> Unit

        if (isAnime) {
            val src = resolveAnimeSource(activity, pkgName, sourceId)
            resolvedId = src.id
            syncPreferences(activity, resolvedId, prefs)
            if (src !is ConfigurableAnimeSource) return emptyList()
            setup = { screen -> src.setupPreferenceScreen(screen) }
        } else {
            val src = resolveMangaSource(activity, pkgName, sourceId)
            resolvedId = src.id
            syncPreferences(activity, resolvedId, prefs)
            if (src !is ConfigurableSource) return emptyList()
            setup = { screen -> src.setupPreferenceScreen(screen) }
        }

        return withContext(Dispatchers.Main) {
            val manager = PreferenceManager(activity)
            manager.sharedPreferencesName = "source_$resolvedId"
            val screen = manager.createPreferenceScreen(activity)
            setup(screen)
            val result = mutableListOf<Map<String, Any?>>()
            collectPreferences(screen, resolvedId, result)
            result
        }
    }

    private fun collectPreferences(
        group: PreferenceGroup,
        sourceId: Long,
        out: MutableList<Map<String, Any?>>,
    ) {
        for (i in 0 until group.preferenceCount) {
            val pref: Preference = group.getPreference(i)
            if (pref is PreferenceGroup) {
                collectPreferences(pref, sourceId, out)
                continue
            }
            val key = pref.key ?: continue
            when (pref) {
                is CheckBoxPreference -> out.add(
                    mapOf(
                        "id" to key.hashCode(),
                        "sourceId" to sourceId,
                        "key" to key,
                        "checkBoxPreference" to mapOf(
                            "title" to (pref.title?.toString() ?: key),
                            "summary" to (pref.summary?.toString() ?: ""),
                            "value" to pref.isChecked,
                        ),
                    ),
                )
                is SwitchPreferenceCompat -> out.add(
                    mapOf(
                        "id" to key.hashCode(),
                        "sourceId" to sourceId,
                        "key" to key,
                        "switchPreferenceCompat" to mapOf(
                            "title" to (pref.title?.toString() ?: key),
                            "summary" to (pref.summary?.toString() ?: ""),
                            "value" to pref.isChecked,
                        ),
                    ),
                )
                is EditTextPreference -> out.add(
                    mapOf(
                        "id" to key.hashCode(),
                        "sourceId" to sourceId,
                        "key" to key,
                        "editTextPreference" to mapOf(
                            "title" to (pref.title?.toString() ?: key),
                            "summary" to (pref.summary?.toString() ?: ""),
                            "value" to (pref.text ?: ""),
                            "dialogTitle" to (pref.dialogTitle?.toString() ?: pref.title?.toString() ?: key),
                            "dialogMessage" to (pref.dialogMessage?.toString() ?: ""),
                            "text" to (pref.text ?: ""),
                        ),
                    ),
                )
                is ListPreference -> {
                    val entries = pref.entries?.map { it.toString() } ?: emptyList()
                    val entryValues = pref.entryValues?.map { it.toString() } ?: emptyList()
                    val idx = entryValues.indexOf(pref.value).let { if (it >= 0) it else 0 }
                    out.add(
                        mapOf(
                            "id" to key.hashCode(),
                            "sourceId" to sourceId,
                            "key" to key,
                            "listPreference" to mapOf(
                                "title" to (pref.title?.toString() ?: key),
                                "summary" to (pref.summary?.toString() ?: ""),
                                "valueIndex" to idx,
                                "entries" to entries,
                                "entryValues" to entryValues,
                            ),
                        ),
                    )
                }
                is MultiSelectListPreference -> {
                    val entries = pref.entries?.map { it.toString() } ?: emptyList()
                    val entryValues = pref.entryValues?.map { it.toString() } ?: emptyList()
                    out.add(
                        mapOf(
                            "id" to key.hashCode(),
                            "sourceId" to sourceId,
                            "key" to key,
                            "multiSelectListPreference" to mapOf(
                                "title" to (pref.title?.toString() ?: key),
                                "summary" to (pref.summary?.toString() ?: ""),
                                "entries" to entries,
                                "entryValues" to entryValues,
                                "values" to pref.values.toList(),
                            ),
                        ),
                    )
                }
            }
        }
    }

    private fun mangaFiltersToJson(filters: List<Filter<*>>): List<Map<String, Any?>> =
        filters.mapNotNull { f ->
            when (f) {
                is Filter.Header -> mapOf("type_name" to "HeaderFilter", "name" to f.name, "type" to "")
                is Filter.Separator -> mapOf("type_name" to "SeparatorFilter", "type" to "")
                is Filter.Text -> mapOf("type_name" to "TextFilter", "name" to f.name, "state" to f.state, "type" to "")
                is Filter.CheckBox -> mapOf("type_name" to "CheckBoxFilter", "name" to f.name, "state" to f.state, "type" to "")
                is Filter.TriState -> mapOf("type_name" to "TriStateFilter", "name" to f.name, "state" to f.state, "type" to "")
                is Filter.Select<*> -> mapOf(
                    "type_name" to "SelectFilter",
                    "name" to f.name,
                    "state" to f.state,
                    "values" to f.values.map {
                        mapOf("type_name" to "SelectOption", "name" to it.toString(), "value" to it.toString())
                    },
                    "type" to "",
                )
                is Filter.Sort -> mapOf(
                    "type_name" to "SortFilter",
                    "name" to f.name,
                    "state" to f.state?.let { mapOf("index" to it.index, "ascending" to it.ascending, "type_name" to "SortState") },
                    "values" to f.values.map {
                        mapOf("type_name" to "SelectOption", "name" to it, "value" to it)
                    },
                    "type" to "",
                )
                is Filter.Group<*> -> mapOf(
                    "type_name" to "GroupFilter",
                    "name" to f.name,
                    "state" to mangaFiltersToJson(f.state.filterIsInstance<Filter<*>>()),
                    "type" to "",
                )
            }
        }

    private fun animeFiltersToJson(filters: List<AnimeFilter<*>>): List<Map<String, Any?>> =
        filters.mapNotNull { f ->
            when (f) {
                is AnimeFilter.Header -> mapOf("type_name" to "HeaderFilter", "name" to f.name, "type" to "")
                is AnimeFilter.Separator -> mapOf("type_name" to "SeparatorFilter", "type" to "")
                is AnimeFilter.Text -> mapOf("type_name" to "TextFilter", "name" to f.name, "state" to f.state, "type" to "")
                is AnimeFilter.CheckBox -> mapOf("type_name" to "CheckBoxFilter", "name" to f.name, "state" to f.state, "type" to "")
                is AnimeFilter.TriState -> mapOf("type_name" to "TriStateFilter", "name" to f.name, "state" to f.state, "type" to "")
                is AnimeFilter.Select<*> -> mapOf(
                    "type_name" to "SelectFilter",
                    "name" to f.name,
                    "state" to f.state,
                    "values" to f.values.map {
                        mapOf("type_name" to "SelectOption", "name" to it.toString(), "value" to it.toString())
                    },
                    "type" to "",
                )
                is AnimeFilter.Sort -> mapOf(
                    "type_name" to "SortFilter",
                    "name" to f.name,
                    "state" to f.state?.let { mapOf("index" to it.index, "ascending" to it.ascending, "type_name" to "SortState") },
                    "values" to f.values.map {
                        mapOf("type_name" to "SelectOption", "name" to it, "value" to it)
                    },
                    "type" to "",
                )
                is AnimeFilter.Group<*> -> mapOf(
                    "type_name" to "GroupFilter",
                    "name" to f.name,
                    "state" to animeFiltersToJson(f.state.filterIsInstance<AnimeFilter<*>>()),
                    "type" to "",
                )
            }
        }

    @Suppress("UNCHECKED_CAST")
    private fun applyMangaFilters(target: FilterList, raw: List<Map<String, Any?>>?) {
        if (raw.isNullOrEmpty()) return
        for (i in 0 until minOf(target.size, raw.size)) {
            val f = target[i]
            val m = raw[i]
            when (f) {
                is Filter.Text -> (m["state"] as? String)?.let { f.state = it }
                is Filter.CheckBox -> (m["state"] as? Boolean)?.let { f.state = it }
                is Filter.TriState -> (m["state"] as? Number)?.toInt()?.let { f.state = it }
                is Filter.Select<*> -> (m["state"] as? Number)?.toInt()?.let { f.state = it }
                is Filter.Sort -> {
                    val s = m["state"] as? Map<*, *>
                    if (s != null) {
                        val idx = (s["index"] as? Number)?.toInt() ?: 0
                        val asc = s["ascending"] as? Boolean ?: true
                        f.state = Filter.Sort.Selection(idx, asc)
                    }
                }
                is Filter.Group<*> -> {
                    val sub = m["state"] as? List<Map<String, Any?>>
                    if (sub != null) {
                        applyMangaFilters(FilterList(f.state.filterIsInstance<Filter<*>>()), sub)
                    }
                }
                else -> {}
            }
        }
    }

    @Suppress("UNCHECKED_CAST")
    private fun applyAnimeFilters(target: AnimeFilterList, raw: List<Map<String, Any?>>?) {
        if (raw.isNullOrEmpty()) return
        for (i in 0 until minOf(target.size, raw.size)) {
            val f = target[i]
            val m = raw[i]
            when (f) {
                is AnimeFilter.Text -> (m["state"] as? String)?.let { f.state = it }
                is AnimeFilter.CheckBox -> (m["state"] as? Boolean)?.let { f.state = it }
                is AnimeFilter.TriState -> (m["state"] as? Number)?.toInt()?.let { f.state = it }
                is AnimeFilter.Select<*> -> (m["state"] as? Number)?.toInt()?.let { f.state = it }
                is AnimeFilter.Sort -> {
                    val s = m["state"] as? Map<*, *>
                    if (s != null) {
                        val idx = (s["index"] as? Number)?.toInt() ?: 0
                        val asc = s["ascending"] as? Boolean ?: true
                        f.state = AnimeFilter.Sort.Selection(idx, asc)
                    }
                }
                is AnimeFilter.Group<*> -> {
                    val sub = m["state"] as? List<Map<String, Any?>>
                    if (sub != null) {
                        applyAnimeFilters(AnimeFilterList(f.state.filterIsInstance<AnimeFilter<*>>()), sub)
                    }
                }
                else -> {}
            }
        }
    }
}
