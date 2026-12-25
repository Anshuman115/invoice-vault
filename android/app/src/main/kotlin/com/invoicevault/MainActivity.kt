package com.invoicevault

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        copySharedFilesAppDocuments(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        copySharedFilesAppDocuments(intent)
        super.onNewIntent(intent)
    }

    // receive_sharing_intent turns links from the Files app into /storage paths,
    // which scoped storage does not let the app read.
    @Suppress("DEPRECATION")
    private fun copySharedFilesAppDocuments(intent: Intent) {
        when (intent.action) {
            Intent.ACTION_SEND ->
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let {
                    intent.putExtra(Intent.EXTRA_STREAM, readableUri(it))
                }
            Intent.ACTION_SEND_MULTIPLE ->
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let {
                    intent.putParcelableArrayListExtra(
                        Intent.EXTRA_STREAM,
                        ArrayList(it.map(::readableUri)),
                    )
                }
        }
    }

    private fun readableUri(uri: Uri): Uri {
        if (uri.authority != "com.android.externalstorage.documents") return uri
        val name = contentResolver
            .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
            ?: return uri
        val copy = File(cacheDir, File(name).name)
        contentResolver.openInputStream(uri)?.use { input ->
            copy.outputStream().use { input.copyTo(it) }
        } ?: return uri
        return Uri.fromFile(copy)
    }
}
