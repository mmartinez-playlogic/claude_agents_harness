```gherkin
# Source: Admin panel page for managing Skin Front OAuth Clients
# Generated from task.md + 01_leader_plan.md

Feature: Skin Front Clients admin page
  As an admin user with permission to manage OAuth clients
  I want to view existing skin-front OAuth clients and create new ones from the admin panel
  So that I can provision client credentials without running the CLI command on production

  Background:
    Given I am authenticated as an admin user
    And my role has the permissions required to view the Global Settings section
    And the following skins exist:
      | skin_code |
      | SKIN_A    |
      | SKIN_B    |
      | SKIN_C    |
    And skin "SKIN_A" already has a passport client of type "client" with id "client-a-id" and secret "secret-a"

  Scenario: Sidebar entry is visible under the Global Settings section
    When I load any admin page
    Then the sidebar shows a link labeled with the translation of "backend.skin_front_clients"
    And the link points to the route "admin.skin_front_clients.index"
    And the link is rendered inside the same permission-gated block that contains the Global Settings entry

  Scenario: Index page lists existing skin-front OAuth clients
    When I GET "/admin/skin-front-clients"
    Then the response status is 200
    And the page layout matches the Global Settings portlet structure
    And the clients table contains a row for "SKIN_A" with:
      | column     | value       |
      | skin_code  | SKIN_A      |
      | id         | client-a-id |
      | public_key | secret-a    |
      | type       | client      |
    And skins with no associated passport client do not appear in the table

  Scenario: Create form renders with allowed options
    When I GET "/admin/skin-front-clients"
    Then the page contains a "Create new client" form
    And the skin dropdown lists every skin from the skins table
    And the client_type dropdown contains the option "client" enabled
    And the client_type dropdown contains the option "password" disabled

  Scenario: Successfully create a new skin-front OAuth client
    Given skin "SKIN_B" has no passport client of type "client"
    When I POST to "admin.skin_front_clients.store" with:
      | field       | value  |
      | skin_code   | SKIN_B |
      | client_type | client |
    Then a new row is inserted in the "oauth_clients" table linked to "SKIN_B"
    And the response redirects to "admin.skin_front_clients.index"
    And a one-time banner is displayed showing the new client's id and plaintext secret
    And the banner provides copy buttons for both id and secret
    And the plaintext secret is not persisted in the session beyond the next request

  Scenario: Duplicate creation for the same skin and type is rejected
    Given skin "SKIN_A" already has a passport client of type "client"
    When I POST to "admin.skin_front_clients.store" with:
      | field       | value  |
      | skin_code   | SKIN_A |
      | client_type | client |
    Then no new row is inserted in the "oauth_clients" table
    And the response redirects back with a flash error message
    And the existing client's secret is not re-exposed

  Scenario: Server-side rejection of disabled "password" client type
    When I POST to "admin.skin_front_clients.store" with:
      | field       | value    |
      | skin_code   | SKIN_B   |
      | client_type | password |
    Then the response status is 302 with validation errors on "client_type"
    And no oauth client is created

  Scenario: Server-side rejection of unknown skin_code
    When I POST to "admin.skin_front_clients.store" with:
      | field       | value         |
      | skin_code   | DOES_NOT_EXIST|
      | client_type | client        |
    Then the response status is 302 with validation errors on "skin_code"
    And no oauth client is created

  Scenario: CSRF token is required on create
    When I POST to "admin.skin_front_clients.store" without a valid CSRF token
    Then the response status is 419
    And no oauth client is created

  Scenario: Unauthorized user cannot access the index page
    Given I am authenticated as a user without permission to view Global Settings
    When I GET "/admin/skin-front-clients"
    Then the response status is 403

  Scenario: Unauthorized user cannot create a client
    Given I am authenticated as a user without permission to create Global Settings
    When I POST to "admin.skin_front_clients.store" with valid parameters
    Then the response status is 403
    And no oauth client is created

  Scenario: CLI command remains functional and equivalent
    Given skin "SKIN_C" has no passport client of type "client"
    When I run the artisan command "pubapi:skin-front-client:create" for skin "SKIN_C" with type "client"
    Then a new oauth client is created for "SKIN_C"
    And the row created is indistinguishable in shape from one created via the admin page

  # TODO: Confirm with reviewer whether authorization should remain piggy-backed on Setting policy
  # or move to a dedicated ability/gate for OAuth client management.
  Scenario: Authorization policy used for the page
    When the controller checks authorization for viewing and creating
    Then the ability checked is documented and matches the intended admin role permissions
```
