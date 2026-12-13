package com.openscaffoldlabs.spokanegolf.core

import java.io.File

object TestPaths {
    /** The repository root (the directory that holds data/, server/ and android/). */
    val repoRoot: File = File(System.getProperty("repo.root") ?: "../..").canonicalFile

    fun repoFile(path: String): File = File(repoRoot, path).also { check(it.exists()) { "missing $it" } }
}
