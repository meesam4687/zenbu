@file:Suppress("PropertyName")

package eu.kanade.tachiyomi.animesource.model

import kotlinx.serialization.json.JsonObject
import mihon.core.common.extensions.EMPTY
import java.io.Serializable

interface SEpisode : Serializable {

    var url: String

    var name: String

    var episode_number: Float

    var fillermark: Boolean

    var scanlator: String?

    var date_upload: Long

    var summary: String?

    var preview_url: String?

    var memo: JsonObject

    var chapter_number: Float
        get() = episode_number
        set(value) {
            episode_number = value
        }

    fun copyFrom(other: SEpisode) {
        name = other.name
        url = other.url
        date_upload = other.date_upload
        episode_number = other.episode_number
        fillermark = other.fillermark
        scanlator = other.scanlator
        summary = other.summary
        preview_url = other.preview_url
        memo = other.memo
    }

    companion object {
        fun create(): SEpisode = SEpisodeImpl()
    }
}

class SEpisodeImpl : SEpisode {

    override var url: String = ""

    override var name: String = ""

    override var episode_number: Float = -1f

    override var fillermark: Boolean = false

    override var scanlator: String? = null

    override var date_upload: Long = 0

    override var summary: String? = null

    override var preview_url: String? = null

    override var memo: JsonObject = JsonObject.EMPTY
}
