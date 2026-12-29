package edu.sgu.sgu_box

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build

internal data class UpdatePackage(
    val name: String,
    val version: String?,
    val code: Long,
    val signers: Set<String>,
) {
    // 下载源和摘要可能经过同一代理，安装前独立对照本机已安装的包。
    fun matchesUpdateOf(installed: UpdatePackage, expectedVersion: String): Boolean =
        name == installed.name &&
            version == expectedVersion &&
            code > installed.code &&
            signers.isNotEmpty() && signers == installed.signers
}

@Suppress("DEPRECATION")
private fun PackageInfo.updatePackage(): UpdatePackage {
    val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        signingInfo?.let {
            if (it.hasMultipleSigners()) it.apkContentsSigners
            else it.signingCertificateHistory?.takeLast(1)?.toTypedArray()
        }
    } else {
        signatures
    }
    return UpdatePackage(
        packageName,
        versionName,
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) longVersionCode else versionCode.toLong(),
        signers.orEmpty().map { it.toCharsString() }.toSet(),
    )
}

@Suppress("DEPRECATION")
internal fun Context.verifyUpdatePackage(path: String, expectedVersion: String): Boolean {
    val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else {
        PackageManager.GET_SIGNATURES
    }
    val installed = packageManager.getPackageInfo(packageName, flags)
    val candidate = packageManager.getPackageArchiveInfo(path, flags) ?: return false
    return candidate.updatePackage().matchesUpdateOf(installed.updatePackage(), expectedVersion)
}
