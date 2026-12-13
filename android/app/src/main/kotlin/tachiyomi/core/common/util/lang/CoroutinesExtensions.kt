package tachiyomi.core.common.util.lang

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import rx.Observable
import rx.Subscription
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

suspend fun <T> withIOContext(block: suspend CoroutineScope.() -> T): T =
    withContext(Dispatchers.IO, block)

suspend fun <T> withUIContext(block: suspend CoroutineScope.() -> T): T =
    withContext(Dispatchers.Main, block)

suspend fun <T> Observable<T>.awaitSingle(): T = suspendCancellableCoroutine { cont ->
    var sub: Subscription? = null
    sub = single().subscribe(
        { result ->
            if (cont.isActive) {
                cont.resume(result)
            }
        },
        { error ->
            if (cont.isActive) {
                cont.resumeWithException(error)
            }
        },
    )
    cont.invokeOnCancellation {
        sub?.unsubscribe()
    }
}
