package eu.kanade.tachiyomi

import android.app.Application
import android.content.pm.PackageManager
import android.os.Build
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get

@Suppress("Unused")
object AppInfo {
    fun getVersionCode(): Int {
        return try {
            val app = Injekt.get<Application>()
            val info = app.packageManager.getPackageInfo(app.packageName, 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode.toInt()
            } else {
                @Suppress("DEPRECATION")
                info.versionCode
            }
        } catch (_: Throwable) {
            1
        }
    }

    fun getVersionName(): String {
        return try {
            val app = Injekt.get<Application>()
            val info = app.packageManager.getPackageInfo(app.packageName, 0)
            info.versionName ?: "1.0.0"
        } catch (_: PackageManager.NameNotFoundException) {
            "1.0.0"
        } catch (_: Throwable) {
            "1.0.0"
        }
    }
}
