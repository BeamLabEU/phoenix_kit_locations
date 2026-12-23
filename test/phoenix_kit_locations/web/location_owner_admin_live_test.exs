defmodule PhoenixKitLocations.Web.LocationOwnerAdminLiveTest do
  @moduledoc "Ownership in the admin UI: the list's owner column and filter, and the form's owner card."

  use PhoenixKitLocations.LiveCase

  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Schemas.Location
  alias PhoenixKitLocations.Test.Repo, as: TestRepo

  defp owned_location(owner, attrs) do
    {:ok, location} = Locations.create_location(attrs, owner_uuid: owner.uuid)
    location
  end

  defp fixture_organization(name) do
    uuid = UUIDv7.generate()

    fixture_user(%{
      uuid: uuid,
      email: "org-#{uuid}@organization.invalid",
      username: nil,
      account_type: "organization",
      organization_name: name,
      managed_by_members: true
    })
  end

  describe "list" do
    setup do
      owner = fixture_user()
      owned_location(owner, %{name: "Seller Warehouse"})
      fixture_location(%{name: "Shared Showroom"})
      %{owner: owner}
    end

    test "shows the owner's name, and Global for unowned rows", %{conn: conn, owner: owner} do
      {:ok, _view, html} = live(conn, "/admin/locations/")

      assert html =~ "Seller Warehouse"
      assert html =~ "Shared Showroom"
      assert html =~ owner.username
      assert html =~ "Global"
    end

    test "the owner's tooltip names its kind next to the email", %{conn: conn, owner: owner} do
      {:ok, _view, html} = live(conn, "/admin/locations/")

      assert html =~ ~s(title="User: #{owner.email}")
    end

    test "an organization without a usable email gets its kind as the tooltip", %{conn: conn} do
      org = fixture_organization("Trinity")
      owned_location(org, %{name: "Org Depot"})

      {:ok, _view, html} = live(conn, "/admin/locations/")

      assert html =~ ~s(title="Organization")
    end

    test "a managed organization shows its name, never its placeholder address", %{conn: conn} do
      org = fixture_organization("Trinity")
      owned_location(org, %{name: "Org Depot"})

      {:ok, _view, html} = live(conn, "/admin/locations/")

      assert html =~ "Trinity"
      refute html =~ "organization.invalid"
    end

    test "?owner=global and ?owner=owned filter the list", %{conn: conn} do
      {:ok, _view, global} = live(conn, "/admin/locations/?owner=global")
      assert global =~ "Shared Showroom"
      refute global =~ "Seller Warehouse"

      {:ok, _view, owned} = live(conn, "/admin/locations/?owner=owned")
      assert owned =~ "Seller Warehouse"
      refute owned =~ "Shared Showroom"
    end

    test "the filter buttons patch the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/")

      html = view |> element("#owner-filter-owned") |> render_click()

      assert_patch(view, "/admin/locations?owner=owned")
      refute html =~ "Shared Showroom"
    end
  end

  describe "form owner card" do
    setup %{conn: conn} do
      scope = fake_scope()
      %{conn: put_test_scope(conn, scope), scope: scope, owner: fixture_user()}
    end

    # The picker's dropdown is client-rendered by core's SearchPicker hook, so
    # drive its events the way the hook does and check the pushed rows.
    defp pick_owner(view, user) do
      assert has_element?(view, "#location-owner-card #owner-search[phx-hook=SearchPicker]")

      render_hook(view, "search_owner", %{"q" => user.email, "limit" => 10})
      uuid = to_string(user.uuid)
      name = user.username
      sublabel = "User · " <> user.email

      assert_push_event(view, "owner_results", %{
        results: [%{kind: "person", uuid: ^uuid, label: ^name, sublabel: ^sublabel} | _]
      })

      html = render_hook(view, "pick_owner", %{"kind" => "person", "uuid" => uuid})
      assert_push_event(view, "owner_staged", %{})
      html
    end

    test "new: a picked owner is set on create", %{conn: conn, owner: owner} do
      {:ok, view, html} = live(conn, "/admin/locations/new")
      assert html =~ "No owner (global)"

      html = pick_owner(view, owner)
      assert html =~ owner.email

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{"name" => "Picked"}) |> render_submit()

      assert Locations.get_location_by(:name, "Picked").owner_uuid == owner.uuid
    end

    test "a one-letter search finds an organization by name and says what it is",
         %{conn: conn} do
      org = fixture_organization("Trinity")
      uuid = to_string(org.uuid)
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      render_hook(view, "search_owner", %{"q" => "t", "limit" => 10})

      assert_push_event(view, "owner_results", %{results: results})

      assert %{label: "Trinity", sublabel: "Organization", kind: "organization"} =
               Enum.find(results, &(&1.uuid == uuid))

      html = render_hook(view, "pick_owner", %{"kind" => "organization", "uuid" => uuid})

      assert has_element?(view, "#location-owner-current", "Trinity")
      assert has_element?(view, "#location-owner-current", "Organization")
      refute html =~ "organization.invalid"
    end

    test "an empty search browses accounts; has_more follows the limit", %{conn: conn} do
      fixture_user()
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      render_hook(view, "search_owner", %{"q" => "", "limit" => 1})

      assert_push_event(view, "owner_results", %{results: [_one], has_more: true})
    end

    test "edit: a managed organization owner shows by name", %{conn: conn} do
      org = fixture_organization("Trinity")
      location = owned_location(org, %{name: "Org HQ"})

      {:ok, view, html} = live(conn, "/admin/locations/#{location.uuid}/edit?tab=settings")

      assert has_element?(view, "#location-owner-current", "Trinity")
      refute html =~ "organization.invalid"
    end

    test "new: without a pick the location is global", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{"name" => "Unpicked"}) |> render_submit()

      assert Locations.get_location_by(:name, "Unpicked").owner_uuid == nil
    end

    test "pick_owner ignores a uuid that isn't in the search results",
         %{conn: conn, owner: owner} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      html = render_click(view, "pick_owner", %{"uuid" => owner.uuid})

      refute html =~ owner.email
    end

    test "edit: shows the current owner, and changing it logs owner_changed",
         %{conn: conn, scope: scope, owner: owner} do
      new_owner = fixture_user()
      location = owned_location(owner, %{name: "Moving"})

      {:ok, view, html} = live(conn, "/admin/locations/#{location.uuid}/edit")
      assert html =~ owner.email

      pick_owner(view, new_owner)

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{"name" => "Moving"}) |> render_submit()

      assert TestRepo.get!(Location, location.uuid).owner_uuid == new_owner.uuid

      assert_activity_logged("location.owner_changed",
        resource_uuid: location.uuid,
        actor_uuid: scope.user.uuid,
        metadata_has: %{"owner_from" => owner.uuid, "owner_to" => new_owner.uuid}
      )
    end

    test "edit: removing the owner makes the location global", %{conn: conn, owner: owner} do
      location = owned_location(owner, %{name: "Released"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")
      html = view |> element("button", "Remove owner") |> render_click()
      assert html =~ "No owner (global)"

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{"name" => "Released"}) |> render_submit()

      assert TestRepo.get!(Location, location.uuid).owner_uuid == nil
    end

    test "edit: saving without touching the owner logs no owner change",
         %{conn: conn, owner: owner} do
      location = owned_location(owner, %{name: "Untouched"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{"name" => "Untouched 2"}) |> render_submit()

      assert TestRepo.get!(Location, location.uuid).owner_uuid == owner.uuid
      refute_activity_logged("location.owner_changed", resource_uuid: location.uuid)
    end
  end
end
