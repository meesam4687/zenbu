# Keep Mihon / Aniyomi extension host runtime APIs intact in release builds
-keep class dev.meesam.zenbu.extensions.** { *; }
-keep class eu.kanade.tachiyomi.** { *; }
-keep interface eu.kanade.tachiyomi.** { *; }
-keep class tachiyomi.** { *; }
-keep class mihon.** { *; }
-keep class uy.kohesive.injekt.** { *; }
-keep interface uy.kohesive.injekt.** { *; }

# Injekt reads injected types from generic superclass signatures of TypeReference subclasses (R8 full mode)
-keep class * extends uy.kohesive.injekt.api.TypeReference { *; }
-keep class * extends uy.kohesive.injekt.api.FullTypeReference { *; }

# Keep dependencies exposed to dynamically loaded extension APKs
-keep,allowoptimization class kotlin.** { public protected *; }
-keep,allowoptimization class kotlin.time.** { public protected *; }
-keep,allowoptimization class kotlin.coroutines.Continuation { *; }
-keep class okhttp3.** { *; }
-keep interface okhttp3.** { *; }
-keepclasseswithmembers class okhttp3.MultipartBody$Builder { *; }
-keep class okio.** { *; }
-keep class com.squareup.zstd.** { *; }
-keep class org.brotli.** { *; }
-keep class org.jsoup.** { *; }
-keep class rx.** { *; }
-keep class fi.iki.elonen.** { *; }
-keep class kotlinx.serialization.** { *; }
-keep class kotlinx.coroutines.** { *; }
-keep class app.cash.quickjs.** { *; }
-keep class com.zhanghai.quickjs.** { *; }
-keep class androidx.preference.** { *; }
-keep class com.alexmercerind.** { *; }

# RxJava 1.x unsafe internals
-dontwarn sun.misc.**
-keepclassmembers class rx.internal.util.unsafe.*ArrayQueue*Field* {
    long producerIndex;
    long consumerIndex;
}
-keepclassmembers class rx.internal.util.unsafe.BaseLinkedQueueProducerNodeRef {
    rx.internal.util.atomic.LinkedQueueNode producerNode;
}
-keepclassmembers class rx.internal.util.unsafe.BaseLinkedQueueConsumerNodeRef {
    rx.internal.util.atomic.LinkedQueueNode consumerNode;
}

# kotlinx.serialization runtime serializers & companions
-keepclassmembers class kotlinx.serialization.json.** {
    *** Companion;
}
-keepclasseswithmembers class kotlinx.serialization.json.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class eu.kanade.**$$serializer { *; }
-keepclassmembers class eu.kanade.** {
    *** Companion;
}
-keepclasseswithmembers class eu.kanade.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class tachiyomi.**$$serializer { *; }
-keepclassmembers class tachiyomi.** {
    *** Companion;
}
-keepclasseswithmembers class tachiyomi.** {
    kotlinx.serialization.KSerializer serializer(...);
}

-keepclassmembers class * implements java.io.Serializable {
    java.lang.Object writeReplace();
    java.lang.Object readResolve();
}

-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
