/**
 * Knowledge article queries. `inherited sharing`: the caller's sharing applies, and
 * `WITH USER_MODE` enforces object and field access.
 */
public inherited sharing class KnowledgeSelector {
    /** The record type of the how-to articles (ADR 0024). */
    public static final String HOW_TO_RECORD_TYPE = 'Collections_How_To';

    /** The published, latest-version how-to articles the user can read, by title. */
    public static List<Knowledge__kav> selectOnlineHowTo(Integer maxRows) {
        return [
            SELECT Title, Summary, UrlName
            FROM Knowledge__kav
            WHERE
                PublishStatus = 'Online'
                AND IsLatestVersion = TRUE
                AND RecordType.DeveloperName = :HOW_TO_RECORD_TYPE
            WITH USER_MODE
            ORDER BY Title
            LIMIT :maxRows
        ];
    }
}
