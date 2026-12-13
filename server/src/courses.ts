// The four City of Spokane municipal courses. A closed set, mirroring SpokaneCourseAllowlist in SpokaneGolfCore and the
// CHECK constraints in db/migrations. There is no way to add a course at runtime.

export const SPOKANE_COURSE_SLUGS = ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"] as const;
export type CourseSlug = (typeof SPOKANE_COURSE_SLUGS)[number];

/** Exact match only: no trimming, case folding or aliases (same rule as the Swift allowlist). */
export function isSpokaneCourseSlug(value: unknown): value is CourseSlug {
  return typeof value === "string" && (SPOKANE_COURSE_SLUGS as readonly string[]).includes(value);
}

export const NOT_A_SPOKANE_COURSE_MESSAGE = "That is not one of the four City of Spokane municipal courses.";
