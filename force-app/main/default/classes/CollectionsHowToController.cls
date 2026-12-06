/**
 * Read-only data for the `collectionsHowToArticles` component on the Collections case page
 * (ADR 0024). `with sharing`: the list shows only articles the person who opens the page may read.
 * The query is in a selector, `WITH USER_MODE`.
 */
public with sharing class CollectionsHowToController {
    private static final Integer MAX_ROWS = 5;

    /** One article in the list. */
    public class Article {
        @AuraEnabled
        public Id id;
        @AuraEnabled
        public String title;
        @AuraEnabled
        public String summary;
        @AuraEnabled
        public String urlName;
    }

    /** The published how-to articles, at most five, by title. */
    @AuraEnabled(cacheable=true)
    public static List<Article> articles() {
        List<Article> result = new List<Article>();
        for (Knowledge__kav record : KnowledgeSelector.selectOnlineHowTo(MAX_ROWS)) {
            Article article = new Article();
            article.id = record.Id;
            article.title = record.Title;
            article.summary = record.Summary;
            article.urlName = record.UrlName;
            result.add(article);
        }
        return result;
    }
}
