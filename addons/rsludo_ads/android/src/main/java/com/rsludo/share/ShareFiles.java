package com.rsludo.share;

import androidx.core.content.FileProvider;

/** Lets the app the player picks read the shared picture. A class of its own, so it never clashes with another library's FileProvider. */
public class ShareFiles extends FileProvider {}
