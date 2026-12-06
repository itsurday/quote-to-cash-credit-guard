/**
 * Quote queries. `inherited sharing`: the caller's sharing applies, and `WITH USER_MODE` enforces
 * object and field access.
 */
public inherited sharing class QuoteSelector {
    /** The account of one quote, or an empty list when the user cannot see the quote. */
    public static List<Quote> selectAccountById(Id quoteId) {
        return [SELECT AccountId FROM Quote WHERE Id = :quoteId WITH USER_MODE];
    }
}
