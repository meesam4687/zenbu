package mihon.core.common.extensions

import kotlinx.serialization.json.JsonObject

private val EMPTY_JSON_OBJECT = JsonObject(emptyMap())

val JsonObject.Companion.EMPTY: JsonObject
    get() = EMPTY_JSON_OBJECT
