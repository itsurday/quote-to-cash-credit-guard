// Gives the user who runs scripts/setup.sh a Knowledge User licence, which a person needs to author or
// read Knowledge articles. Safe to run again.
User current = [SELECT Id, UserPermissionsKnowledgeUser FROM User WHERE Id = :UserInfo.getUserId()];
if (!current.UserPermissionsKnowledgeUser) {
    current.UserPermissionsKnowledgeUser = true;
    update current;
}
