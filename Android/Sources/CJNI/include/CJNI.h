// jni.h for XPathJNI. The NDK's sysroot carries it; no other platform
// this package builds on loads the library, so elsewhere it is empty.
#ifndef CJNI_H
#define CJNI_H
#if defined(__ANDROID__)
#include <jni.h>
#endif
#endif
