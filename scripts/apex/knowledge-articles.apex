// Three synthetic how-to articles for collections agents, published. Safe to run again: an article
// whose URL name exists is left alone. Text is generic and uses no company names.
Id recordTypeId = Schema.SObjectType.Knowledge__kav.getRecordTypeInfosByDeveloperName()
    .get('Collections_How_To')
    .getRecordTypeId();

Map<String, String[]> articles = new Map<String, String[]>{
    'Offer-a-payment-plan' => new List<String>{
        'Offer a payment plan',
        'How to offer a customer a payment plan for a past due invoice.',
        '<ol><li>Open the past due invoice on the case and confirm the amount owed.</li>' +
        '<li>Ask the customer for the amount they can pay now and the date of each later payment.</li>' +
        '<li>Agree no more than four payments, with the last one inside 60 days.</li>' +
        '<li>Write the plan in a case comment and set a follow-up task for the first payment date.</li></ol>'
    },
    'Handle-an-invoice-dispute' => new List<String>{
        'Handle an invoice dispute',
        'How to record and route a customer dispute about an invoice.',
        '<ol><li>Ask which invoice line the customer disputes and why.</li>' +
        '<li>Write the reason and the disputed amount in a case comment.</li>' +
        '<li>Send the case to Finance for review and tell the customer a reply comes in 5 working days.</li>' +
        '<li>Ask for payment of the undisputed part of the invoice.</li></ol>'
    },
    'Release-a-credit-hold' => new List<String>{
        'Release a credit hold',
        'How to release a credit hold on an account after the past due amount is paid.',
        '<ol><li>Open the account and check that the past due amount is zero.</li>' +
        '<li>If the amount is not zero, check for a payment plan with all payments on time.</li>' +
        '<li>Ask Finance to release the hold. Agents do not clear it themselves.</li>' +
        '<li>Tell the customer that new quotes can be approved after the release.</li></ol>'
    }
};

Set<String> existing = new Set<String>();
for (Knowledge__kav article : [
    SELECT UrlName
    FROM Knowledge__kav
    WHERE UrlName IN :articles.keySet()
]) {
    existing.add(article.UrlName);
}
List<Knowledge__kav> created = new List<Knowledge__kav>();
for (String urlName : articles.keySet()) {
    if (existing.contains(urlName)) {
        continue;
    }
    String[] text = articles.get(urlName);
    created.add(
        new Knowledge__kav(
            Title = text[0],
            Summary = text[1],
            UrlName = urlName,
            Steps__c = text[2],
            Language = 'en_US',
            RecordTypeId = recordTypeId
        )
    );
}
insert created;
for (Knowledge__kav article : [
    SELECT KnowledgeArticleId
    FROM Knowledge__kav
    WHERE Id IN :created
]) {
    KbManagement.PublishingService.publishArticle(article.KnowledgeArticleId, true);
}
