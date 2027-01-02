package cn.gdou.xiuhong

/** 单门课在桌面组件中的时间，旧快照缺少实际时刻时沿用节次。 */
internal data class WidgetCourseTimes(val start: Int?, val end: Int?) {
    fun isOngoing(now: Int): Boolean =
        start != null && end != null && now >= start && now < end

    fun hasEnded(now: Int): Boolean = end != null && now >= end

    fun remainingMinutes(nowMs: Long): Int {
        val remaining = (end ?: return 0) * 60_000L - nowMs
        return if (remaining <= 0) 0 else ((remaining + 59_999) / 60_000).toInt()
    }

    companion object {
        fun fromSnapshot(
            actualStart: Int?,
            actualEnd: Int?,
            sectionStart: Int?,
            sectionEnd: Int?
        ): WidgetCourseTimes {
            if (actualStart != null && actualEnd != null &&
                actualStart in 0..1439 && actualEnd in 0..1439 &&
                actualEnd > actualStart
            ) {
                return WidgetCourseTimes(actualStart, actualEnd)
            }
            return WidgetCourseTimes(
                sectionStart?.takeIf { it in 0..1439 },
                sectionEnd?.takeIf { it in 0..1439 }
            )
        }
    }
}
