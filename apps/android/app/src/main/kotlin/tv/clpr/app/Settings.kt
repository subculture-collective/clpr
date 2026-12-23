package tv.clpr.app

import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
data class PrivacySettings(val profileVisibility: String, val showKarmaPublicly: Boolean)

@Serializable
class SettingsAnswer(val settings: PrivacySettings)

/** What a broadcaster decided about their clips in countdowns. */
@Serializable
data class CountdownControls(val excluded: Boolean, val exclusionSource: String?, val featured: Boolean)

/** Two-step sign-in. */
@Serializable
class MfaStatus(
    val enabled: Boolean,
    val enrolledAt: Instant?,
    val backupCodesRemaining: Int,
    /** The account's role needs it. */
    val required: Boolean,
)

/** Secrets: keep them out of logs and saved state. */
@Serializable
class MfaEnrollment(val secret: String, val qrCodeUrl: String, val backupCodes: List<String>)

@Serializable
class BackupCodes(val backupCodes: List<String>)

@Serializable
class TrustedDevice(val id: Long, val deviceName: String?, val trustedAt: Instant, val expiresAt: Instant)

@Serializable
class TrustedDevices(val devices: List<TrustedDevice>?)

@Serializable
class Statistics(
    val clipsUpvoted: Int,
    val clipsDownvoted: Int,
    val commentsPosted: Int,
    val clipsFavorited: Int,
    val searchesPerformed: Int,
    val daysActive: Int,
    val totalKarmaEarned: Int,
    val lastActiveAt: Instant?,
)

@Serializable
class Reputation(
    val karmaPoints: Int,
    val rank: String,
    val trustScore: Int,
    val engagementScore: Int,
    val badges: List<Badge>?,
)

@Serializable
class Badge(val name: String, val description: String, val icon: String)

/** What someone chose to see more of. */
@Serializable
class Interests(val preferredTopics: List<String>?, val preferredTags: List<String>?, val onboardingCompleted: Boolean)

@Serializable
class TagChoice(val id: String, val name: String, val displayName: String?)

@Serializable
class TagChoices(val tags: List<TagChoice>?)

suspend fun ApiClient.privacySettings(): PrivacySettings = get<SettingsAnswer>("users/me/settings").settings

suspend fun ApiClient.save(settings: PrivacySettings) {
    text(
        Method.PUT, "users/me/settings",
        buildJsonObject {
            put("profile_visibility", settings.profileVisibility)
            put("show_karma_publicly", settings.showKarmaPublicly)
        },
    )
}

suspend fun ApiClient.countdownControls(): CountdownControls =
    get<Envelope<CountdownControls>>("users/me/countdowns").data

suspend fun ApiClient.excludeFromCountdowns(excluded: Boolean): CountdownControls =
    send<Envelope<CountdownControls>>(
        Method.PUT, "users/me/countdowns/exclusion", buildJsonObject { put("excluded", excluded) },
    ).data

suspend fun ApiClient.stopFeaturing(): CountdownControls =
    send<Envelope<CountdownControls>>(Method.DELETE, "users/me/countdowns/feature").data

suspend fun ApiClient.mfaStatus(): MfaStatus = get("auth/mfa/status")

suspend fun ApiClient.startTwoStep(): MfaEnrollment = send(Method.POST, "auth/mfa/enroll")

private fun code(code: String) = buildJsonObject { put("code", code) }

suspend fun ApiClient.confirmTwoStep(code: String) {
    text(Method.POST, "auth/mfa/verify-enrollment", code(code))
}

suspend fun ApiClient.newBackupCodes(code: String): List<String> =
    send<BackupCodes>(Method.POST, "auth/mfa/regenerate-backup-codes", code(code)).backupCodes

suspend fun ApiClient.turnOffTwoStep(code: String) {
    text(Method.POST, "auth/mfa/disable", code(code))
}

suspend fun ApiClient.trustedDevices(): List<TrustedDevice> =
    get<TrustedDevices>("auth/mfa/trusted-devices").devices.orEmpty()

suspend fun ApiClient.removeTrustedDevice(id: Long) {
    text(Method.DELETE, "auth/mfa/trusted-devices/$id")
}

/** Null until the server has recorded something. */
suspend fun ApiClient.statistics(): Statistics? = try {
    get<Statistics>("users/me/stats")
} catch (error: ApiError.Server) {
    if (error.status != 404) throw error
    null
}

suspend fun ApiClient.reputation(userId: String): Reputation = get("users/$userId/reputation")

suspend fun ApiClient.interests(): Interests = get("recommendations/preferences")

suspend fun ApiClient.featuredTopics(): List<Topic> =
    get<TopicResponse>("categories", "featured" to "true").categories.orEmpty()

suspend fun ApiClient.popularTags(): List<TagChoice> =
    get<TagChoices>("tags", "sort" to "popularity", "limit" to "24").tags.orEmpty()

private fun strings(values: Collection<String>) = JsonArray(values.map(::JsonPrimitive))

/** Changes the topics and tags, and leaves the followed creators as they are. */
suspend fun ApiClient.saveInterests(topics: Collection<String>, tags: Collection<String>) {
    text(
        Method.PUT, "recommendations/preferences",
        buildJsonObject {
            put("preferred_topics", strings(topics))
            put("preferred_tags", strings(tags))
        },
    )
}

/** The choices after a first sign-in. The API wants at least one. */
suspend fun ApiClient.finishOnboarding(
    creators: Collection<String>, topics: Collection<String>, tags: Collection<String>,
) {
    creators.forEach { text(Method.POST, "broadcasters/$it/follow") }
    send<JsonObject>(
        Method.POST, "recommendations/onboarding",
        buildJsonObject {
            put("followed_creators", strings(creators))
            put("preferred_topics", strings(topics))
            put("preferred_tags", strings(tags))
        },
    )
}
