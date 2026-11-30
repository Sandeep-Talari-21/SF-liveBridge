/**
 * @description Simple health check used to verify the CI/CD pipeline end to end.
 *              If this class exists in an org, the pipeline deployed to it successfully.
 */
public with sharing class LiveBridgeHealthCheck {
    public static final String STATUS_OK = 'OK';

    /**
     * @description Returns the health status of the LiveBridge application.
     * @return      'OK' when the application is deployed and running
     */
    public static String getStatus() {
        return STATUS_OK;
    }

    /**
     * @description Describes which org this LiveBridge instance is running in.
     * @return      A sentence containing the current org Id
     */
    public static String describe() {
        return 'LiveBridge is running in org ' + UserInfo.getOrganizationId();
    }
}
