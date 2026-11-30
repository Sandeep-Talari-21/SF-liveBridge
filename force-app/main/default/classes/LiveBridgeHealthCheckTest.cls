/**
 * @description Tests for LiveBridgeHealthCheck.
 */
@IsTest
private class LiveBridgeHealthCheckTest {
    @IsTest
    static void returnsOkStatus() {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Assert.areEqual('OK', LiveBridgeHealthCheck.getStatus(), 'Health check should report OK');
        }
    }

    @IsTest
    static void describesCurrentOrg() {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            String description = LiveBridgeHealthCheck.describe();
            Assert.isTrue(description.contains(UserInfo.getOrganizationId()), 'Description should include the org Id');
        }
    }
}
