package com.ember.relay

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Size
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

/**
 * 把收到的文件写进公共「下载」目录。
 *
 * 为什么自己写而不是用现成插件：试过 media_store_plus，它自带 compileSdk 33，
 * 而它依赖的 androidx 组件要求 ≥34，导致 `checkReleaseAarMetadata` 直接失败；
 * 在根 gradle 里强改子模块 compileSdk 也没生效。这段逻辑本身只有几十行，
 * 自己实现反而更可控，也不用跟着第三方插件的生命周期走。
 *
 * Android 10（API 29）起走 MediaStore，**不需要任何存储权限**；
 * 更低的版本退回直接写文件，用清单里已声明的 WRITE_EXTERNAL_STORAGE。
 */
class MainActivity : FlutterActivity() {

    private companion object {
        const val CHANNEL = "com.ember.relay/save"
        const val PICK_CHANNEL = "com.ember.relay/pick"
        const val MULTICAST_CHANNEL = "com.ember.relay/multicast"
        const val REQ_PICK_IMAGES = 4701
        const val REQ_MEDIA_PERM = 4702
        const val ALBUM = "Ferry"
    }

    /**
     * 多播锁。安卓不持有它时，系统会把 UDP 广播/组播包直接过滤掉，
     * 表现为"单播能连、设备列表永远空"。
     *
     * 只在这个 App 里持一把，用引用计数在 Dart 侧管理，原生侧不重复创建。
     */
    private var multicastLock: WifiManager.MulticastLock? = null

    /** 相册选择器还没返回时挂在这里，避免重复打开。 */
    private var pendingPick: MethodChannel.Result? = null

    /** 媒体权限请求还没回调时挂在这里。 */
    private var pendingPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val path = call.argument<String>("path")
                        val name = call.argument<String>("name")
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        if (path.isNullOrBlank() || name.isNullOrBlank()) {
                            result.error("bad_args", "path/name 不能为空", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val ok = saveToDownloads(File(path), name, mime)
                            result.success(ok)
                        } catch (e: Exception) {
                            result.error("save_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 多播锁：Dart 侧在开始/停止发现时调用。拿不到也不会崩，只是可能收不到广播。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MULTICAST_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> result.success(acquireMulticastLock())
                    "release" -> {
                        releaseMulticastLock()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PICK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isPhotoPickerAvailable" -> result.success(hasPhotoPicker())
                    "pickMedia" -> pickMedia(call.argument<Int>("max") ?: 30, result)
                    "listAlbums" -> result.success(listAlbums(call.argument<String>("type") ?: "image"))
                    "bootstrap" -> {
                        val limit = call.argument<Int>("limit") ?: 2000
                        // 关键：查询放到后台线程。兼容运行时里 contentResolver 可能迟迟不返回，
                        // 跑在平台线程上会把渲染和输入一起卡死（表现就是界面转圈然后 ANR 闪退）。
                        // 放后台后，Dart 侧超时还能正常生效，界面也不会冻。
                        Thread {
                            val json = try {
                                bootstrapJson(limit)
                            } catch (t: Throwable) {
                                ""
                            }
                            runOnUiThread { result.success(json) }
                        }.start()
                    }
                    "listMedia" -> result.success(
                        listMedia(
                            call.argument<String>("type") ?: "image",
                            call.argument<String>("albumId"),
                            call.argument<Int>("limit") ?: 2000,
                        )
                    )
                    "hasMediaPermission" -> result.success(hasMediaPermission())
                    "requestMediaPermission" -> requestMediaPermission(result)
                    else -> result.notImplemented()
                }
            }
    }

    // ---------------- 系统相册选择器（Android 13+） ----------------

    /**
     * Android 13（API 33）起系统自带相册选择器，即 `MediaStore.ACTION_PICK_IMAGES`。
     *
     * 为什么要换掉 file_picker：它走的是 `ACTION_GET_CONTENT`，由系统的
     * DocumentsUI 响应——那是个"文件浏览器"，按目录组织、没有相册时间线，
     * 用户在一堆文件夹里找图很难受。而 ACTION_PICK_IMAGES 是相册式网格，
     * 按时间排、可多选、还能只看到图片和视频。
     *
     * 另外它**不需要任何权限**：系统只把用户选中的那几项授权给我们。
     */
    private fun hasPhotoPicker(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU

    private fun pickMedia(max: Int, result: MethodChannel.Result) {
        if (!hasPhotoPicker()) {
            result.error("not_supported", "系统相册选择器需要 Android 13 及以上", null)
            return
        }
        if (pendingPick != null) {
            result.error("busy", "上一次选择还没结束", null)
            return
        }

        val limit = max.coerceAtLeast(1).coerceAtMost(MediaStore.getPickImagesMaxLimit())
        val intent = Intent(MediaStore.ACTION_PICK_IMAGES).apply {
            // 只给 image/* 的话视频不会出现；用 */* + EXTRA_MIME_TYPES 才能两者都要。
            type = "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
            putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, limit)
        }
        pendingPick = result
        try {
            startActivityForResult(intent, REQ_PICK_IMAGES)
        } catch (e: android.content.ActivityNotFoundException) {
            // 个别 ROM 把系统选择器裁掉了：当作"不支持"处理，让 Dart 侧回退到 file_picker，
            // 而不是弹一个"选择失败"把用户堵死。
            pendingPick = null
            result.error("not_supported", "这台设备没有系统相册选择器", null)
        } catch (e: Exception) {
            pendingPick = null
            result.error("pick_failed", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQ_PICK_IMAGES) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingPick
        pendingPick = null
        if (result == null) return

        if (resultCode != RESULT_OK || data == null) {
            result.success("[]") // 用户取消，安静返回
            return
        }

        val uris = mutableListOf<Uri>()
        data.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
        }
        if (uris.isEmpty()) data.data?.let { uris.add(it) }

        // 复制到沙盒放在后台线程：几十张原图会卡住主线程。
        Thread {
            try {
                val parts = uris.mapNotNull { uri -> copyToCache(uri) }
                val json = parts.joinToString(",", "[", "]") { (path, name) ->
                    "{\"path\":${JSONObject.quote(path)},\"name\":${JSONObject.quote(name)}}"
                }
                runOnUiThread { result.success(json) }
            } catch (e: Exception) {
                runOnUiThread { result.error("pick_failed", e.message, null) }
            }
        }.start()
    }

    /**
     * 把选择器给的内容 URI 落到应用缓存里。
     *
     * 必须要复制：选择器给的授权是临时的，而传输可能持续几分钟，期间进程被杀或
     * 授权过期都会让读取中断。复制之后文件归我们管，传多久都不怕。
     */
    private fun copyToCache(uri: Uri): Pair<String, String>? {
        val resolver = contentResolver
        var name = queryDisplayName(uri) ?: uri.lastPathSegment ?: "file"
        if (!name.contains('.')) {
            val ext = resolver.getType(uri)
                ?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
            if (!ext.isNullOrEmpty()) name = "$name.$ext"
        }

        val dir = File(cacheDir, "picked/${System.currentTimeMillis()}")
        if (!dir.exists() && !dir.mkdirs()) return null

        val stem = name.substringBeforeLast('.', name)
        val suffix = name.substringAfterLast('.', "").let { if (it.isEmpty()) "" else ".$it" }
        var target = File(dir, name)
        var n = 1
        while (target.exists()) {
            target = File(dir, "$stem ($n)$suffix")
            n++
        }

        val input = resolver.openInputStream(uri) ?: return null
        input.use { stream -> target.outputStream().use { stream.copyTo(it) } }
        return target.absolutePath to name
    }

    private fun queryDisplayName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
    } catch (e: Exception) {
        null
    }

    /**
     * 按 MediaStore 统计相册，并带上封面与 id。
     *
     * 自绘选择器就靠它列相册。按 `date_added DESC` 排序，所以每个桶第一次出现的那一项
     * 正好是最新的，拿它当封面。
     *
     * 外层包 try：某些兼容运行时的权限模型可能和原生不同，
     * `query` 抛 SecurityException 会把整个应用打崩，这里统一降级成"空相册"。
     */
    private fun listAlbums(type: String): String = try {
        listAlbumsImpl(type)
    } catch (e: Throwable) {
        JSONObject().put("total", 0).put("albumCount", 0).put("albums", JSONArray()).toString()
    }

    private fun listAlbumsImpl(type: String): String {
        val collection = if (type == "video") {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        val projection = arrayOf(
            MediaStore.MediaColumns.BUCKET_ID,
            MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns._ID,
        )

        data class Bucket(var name: String, var count: Int, var cover: String, var newest: Long, var coverId: Long)

        val buckets = HashMap<String, Bucket>()
        var total = 0
        contentResolver.query(
            collection, projection, null, null,
            "${MediaStore.MediaColumns.DATE_ADDED} DESC"
        )?.use { c ->
            val idIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.BUCKET_ID)
            val nameIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
            val pathIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATA)
            val dateIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_ADDED)
            val mediaIdIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            while (c.moveToNext()) {
                total++
                val id = c.getString(idIdx) ?: "unknown"
                val name = c.getString(nameIdx) ?: "(未命名)"
                val path = c.getString(pathIdx) ?: ""
                val date = c.getLong(dateIdx)
                val mediaId = c.getLong(mediaIdIdx)
                val b = buckets[id]
                if (b == null) {
                    buckets[id] = Bucket(name, 1, path, date, mediaId)
                } else {
                    b.count++
                    if (date > b.newest) {
                        b.newest = date
                        b.cover = path
                        b.coverId = mediaId
                    }
                }
            }
        }

        val arr = JSONArray()
        buckets.entries.sortedByDescending { it.value.newest }.forEach { e ->
            // 视频相册的封面是 mp4，Flutter 那边没法直接画，换成生成的缩略图
            val cover = if (type == "video") {
                videoThumbnail(e.value.coverId) ?: e.value.cover
            } else {
                e.value.cover
            }
            arr.put(
                JSONObject()
                    .put("id", e.key)
                    .put("name", e.value.name)
                    .put("count", e.value.count)
                    .put("cover", cover)
            )
        }
        return JSONObject()
            .put("total", total)
            .put("albumCount", buckets.size)
            .put("albums", arr)
            .toString()
    }

    /**
     * 列出某个相册（[albumId] 为空则全部）的媒体项，按时间倒序。
     *
     * 只回文件路径，不回内容：传输层要的就是路径，Flutter 那边 `Image.file` 直接能画，
     * 省掉一次「生成缩略图再拷一份」的开销。
     *
     * 同样的道理包一层 try，失败返回空数组。
     */
    private fun listMedia(type: String, albumId: String?, limit: Int): String = try {
        listMediaImpl(type, albumId, limit)
    } catch (e: Throwable) {
        "[]"
    }

    private fun listMediaImpl(type: String, albumId: String?, limit: Int): String {
        val isVideo = type == "video"
        val collection = if (isVideo) {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        val projection = mutableListOf(
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns._ID,
        )
        if (isVideo) projection.add(MediaStore.Video.Media.DURATION)

        val selection = if (albumId.isNullOrEmpty()) null else "${MediaStore.MediaColumns.BUCKET_ID} = ?"
        val args = if (albumId.isNullOrEmpty()) null else arrayOf(albumId)

        val arr = JSONArray()
        contentResolver.query(
            collection, projection.toTypedArray(), selection, args,
            "${MediaStore.MediaColumns.DATE_ADDED} DESC"
        )?.use { c ->
            val pathIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATA)
            val nameIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val dateIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_ADDED)
            val idIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val durIdx = if (isVideo) c.getColumnIndexOrThrow(MediaStore.Video.Media.DURATION) else -1
            var n = 0
            while (c.moveToNext() && n < limit) {
                val path = c.getString(pathIdx) ?: continue
                if (path.isEmpty()) continue
                // 视频没法用 Image.file 直接画，给一张生成的缩略图；图片本身就是自己的缩略图。
                val thumb = if (isVideo) {
                    videoThumbnail(c.getLong(idIdx)) ?: ""
                } else {
                    path
                }
                arr.put(
                    JSONObject()
                        .put("path", path)
                        .put("name", c.getString(nameIdx) ?: File(path).name)
                        .put("date", c.getLong(dateIdx))
                        .put("video", isVideo)
                        .put("thumb", thumb)
                        .put("duration", if (durIdx >= 0) c.getLong(durIdx) else 0L)
                )
                n++
            }
        }
        return arr.toString()
    }

    /**
     * 生成/取用视频缩略图，缓存在 `cacheDir/vthumbs/<id>.jpg`。
     *
     * 为什么必须做：Flutter 的 `Image.file` 只能解图片，喂 mp4 会走 errorBuilder，
     * 表现就是一片空白。视频格子和视频相册的封面都得用它。
     */
    private fun videoThumbnail(mediaId: Long): String? {
        val dir = File(cacheDir, "vthumbs")
        if (!dir.exists() && !dir.mkdirs()) return null
        val out = File(dir, "$mediaId.jpg")
        if (out.exists() && out.length() > 0) return out.absolutePath

        return try {
            val uri = ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, mediaId)
            val bitmap: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                contentResolver.loadThumbnail(uri, Size(320, 320), null)
            } else {
                MediaStore.Video.Thumbnails.getThumbnail(
                    contentResolver, mediaId, MediaStore.Video.Thumbnails.MINI_KIND, null
                )
            }
            if (bitmap == null) return null
            FileOutputStream(out).use { bitmap.compress(Bitmap.CompressFormat.JPEG, 82, it) }
            bitmap.recycle()
            out.absolutePath
        } catch (e: Exception) {
            null
        }
    }

    // ---------------- 媒体读取权限 ----------------

    /** 读相册要权限：Android 13 起是 READ_MEDIA_IMAGES/VIDEO，之前是 READ_EXTERNAL_STORAGE。 */
    private fun mediaPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
        } else {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }

    private fun hasMediaPermission(): Boolean = try {
        mediaPermissions().all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
    } catch (e: Throwable) {
        false
    }

    private fun requestMediaPermission(result: MethodChannel.Result) {
        if (hasMediaPermission()) {
            result.success(true)
            return
        }
        if (pendingPermission != null) {
            result.error("busy", "上一次授权请求还没结束", null)
            return
        }
        pendingPermission = result
        try {
            requestPermissions(mediaPermissions(), REQ_MEDIA_PERM)
        } catch (e: Throwable) {
            // 兼容运行时可能没有这个弹窗流程：直接告诉 Dart 没拿到权限，
            // 让它回退到不需要权限的系统选择器，别干等。
            pendingPermission = null
            result.success(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQ_MEDIA_PERM) {
            val r = pendingPermission
            pendingPermission = null
            r?.success(grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED })
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    /**
     * 一次性取回自绘选择器需要的全部数据（相册 + 全部媒体项）。
     *
     * 为什么合并成一个方法：之前 Dart 侧要连发 4 次（图片相册/视频相册/图片项/视频项），
     * 每次都单独计时，一旦运行时不通，最坏要等 10+10+15+15 秒，直接触发 ANR。
     * 合成一次只有一个超时，失败也能立刻收场。
     */
    private fun bootstrapJson(limit: Int): String {
        val out = JSONObject()
        out.put(
            "imageAlbums",
            runCatching { JSONObject(listAlbumsImpl("image")).optJSONArray("albums") }.getOrNull() ?: JSONArray()
        )
        out.put(
            "videoAlbums",
            runCatching { JSONObject(listAlbumsImpl("video")).optJSONArray("albums") }.getOrNull() ?: JSONArray()
        )
        out.put(
            "images",
            runCatching { JSONArray(listMediaImpl("image", null, limit)) }.getOrNull() ?: JSONArray()
        )
        out.put(
            "videos",
            runCatching { JSONArray(listMediaImpl("video", null, limit)) }.getOrNull() ?: JSONArray()
        )
        return out.toString()
    }

    private fun saveToDownloads(source: File, name: String, mime: String): Boolean {
        if (!source.exists()) return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveViaMediaStore(source, name, mime)
        } else {
            saveLegacy(source, name)
        }
    }

    /** API 29+：交给 MediaStore，系统负责落盘与命名，无需权限。 */
    private fun saveViaMediaStore(source: File, name: String, mime: String): Boolean {
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mime)
            put(MediaStore.Downloads.RELATIVE_PATH,
                "${Environment.DIRECTORY_DOWNLOADS}/$ALBUM")
            // 写入过程对其它 App 不可见，避免它们读到半截文件。
            put(MediaStore.Downloads.IS_PENDING, 1)
        }

        val resolver = contentResolver
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: return false

        return try {
            resolver.openOutputStream(uri)?.use { out ->
                source.inputStream().use { input -> input.copyTo(out) }
            } ?: return false

            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            true
        } catch (e: Exception) {
            // 失败时把这行半成品记录删掉，别在「下载」里留个空文件。
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }

    /** API 29 以下：直接写到公共下载目录，依赖 WRITE_EXTERNAL_STORAGE。 */
    private fun saveLegacy(source: File, name: String): Boolean {
        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            ALBUM
        )
        if (!dir.exists() && !dir.mkdirs()) return false
        var target = File(dir, name)
        if (target.exists()) {
            val stem = name.substringBeforeLast('.', name)
            val ext = name.substringAfterLast('.', "")
            val suffix = if (ext.isEmpty()) "" else ".$ext"
            var n = 1
            while (target.exists()) {
                target = File(dir, "$stem ($n)$suffix")
                n++
            }
        }
        source.copyTo(target, overwrite = false)
        return target.exists()
    }

    // ---- 多播锁（发现功能依赖，见 Dart 侧 MulticastLock） --------------------

    /**
     * 拿到多播锁，返回当前是否持有。
     *
     * 引用计数在 Dart 侧统一管理，这里不重复计数：Dart 说"放"就真放。
     */
    private fun acquireMulticastLock(): Boolean {
        return try {
            if (multicastLock == null) {
                val wifi =
                    applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                multicastLock = wifi.createMulticastLock("ferry-mcast").apply {
                    setReferenceCounted(false)
                }
            }
            val lock = multicastLock
            if (lock != null && !lock.isHeld) lock.acquire()
            lock?.isHeld ?: false
        } catch (e: Exception) {
            false
        }
    }

    private fun releaseMulticastLock() {
        try {
            val lock = multicastLock
            if (lock != null && lock.isHeld) lock.release()
        } catch (_: Exception) {
            // 放下失败无副作用：下一次 acquire 前会重置。
        }
    }
}
