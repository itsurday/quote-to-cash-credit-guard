/**
 * The how-to list on the Collections case page (ADR 0024). The agent persona holds only the
 * Collections_Agent permission set and the Knowledge User licence.
 */
@IsTest
private class CollectionsHowToControllerTest {
    private static final String PLATFORM_PROFILE = 'Minimum Access - Salesforce';

    @IsTest
    static void agentSeesPublishedHowToArticles() {
        User agent = agent();
        article('How-to-test-one', 'Test how-to one', true);
        article('How-to-test-two', 'Test how-to two', true);

        List<CollectionsHowToController.Article> articles;
        System.runAs(agent) {
            articles = CollectionsHowToController.articles();
        }

        Assert.areEqual(2, articles.size());
        Assert.areEqual('Test how-to one', articles[0].title, 'Title order');
        Assert.areEqual('How-to-test-one', articles[0].urlName);
        Assert.isNotNull(articles[0].id);
        Assert.areEqual('Summary of Test how-to one', articles[0].summary);
    }

    @IsTest
    static void draftArticlesAreNotListed() {
        User agent = agent();
        article('How-to-published', 'Published how-to', true);
        article('How-to-draft', 'Draft how-to', false);

        List<CollectionsHowToController.Article> articles;
        System.runAs(agent) {
            articles = CollectionsHowToController.articles();
        }

        Assert.areEqual(1, articles.size(), 'Only the Online article');
        Assert.areEqual('Published how-to', articles[0].title);
    }

    @IsTest
    static void emptyListWhenThereAreNoArticles() {
        User agent = agent();

        List<CollectionsHowToController.Article> articles;
        System.runAs(agent) {
            articles = CollectionsHowToController.articles();
        }

        Assert.isTrue(articles.isEmpty());
    }

    @IsTest
    static void listIsCappedAtFive() {
        User agent = agent();
        for (Integer i = 0; i < 6; i++) {
            article('How-to-cap-' + i, 'Cap how-to ' + i, true);
        }

        List<CollectionsHowToController.Article> articles;
        System.runAs(agent) {
            articles = CollectionsHowToController.articles();
        }

        Assert.areEqual(5, articles.size());
    }

    private static void article(String urlName, String title, Boolean publish) {
        Knowledge__kav draft = new Knowledge__kav(
            Title = title,
            Summary = 'Summary of ' + title,
            UrlName = urlName,
            Language = 'en_US',
            RecordTypeId = Schema.SObjectType.Knowledge__kav.getRecordTypeInfosByDeveloperName()
                .get('Collections_How_To')
                .getRecordTypeId()
        );
        // Fixtures say `as system`: at this API version Apex runs in user mode unless told otherwise.
        insert as system draft;
        if (publish) {
            KbManagement.PublishingService.publishArticle(
                [SELECT KnowledgeArticleId FROM Knowledge__kav WHERE Id = :draft.Id]
                .KnowledgeArticleId,
                true
            );
        }
    }

    private static User agent() {
        User person = new User(
            Alias = 'howto',
            Email = 'howto@example.com',
            LastName = 'How To Agent',
            Username = 'howto.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = :PLATFORM_PROFILE]
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            UserPermissionsKnowledgeUser = true
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert person;
            insert new PermissionSetAssignment(
                AssigneeId = person.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'Collections_Agent']
                .Id
            );
        }
        return person;
    }
}
