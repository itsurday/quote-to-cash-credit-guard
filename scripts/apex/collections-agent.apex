// Puts the user who runs scripts/setup.sh in the collections team. Safe to run again.
// The group is a member of the Collections queue and receives AR customer accounts.
Id groupId = [
    SELECT Id
    FROM Group
    WHERE DeveloperName = 'Collections_Account_Access' AND Type = 'Regular'
]
.Id;
if (
    [
        SELECT COUNT()
        FROM GroupMember
        WHERE GroupId = :groupId AND UserOrGroupId = :UserInfo.getUserId()
    ] == 0
) {
    insert new GroupMember(GroupId = groupId, UserOrGroupId = UserInfo.getUserId());
}
