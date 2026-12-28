defmodule PhoenixKitLocations.Web.ProjectSitesLiveTest do
  @moduledoc """
  The projects hub's Sites tab: configured by raw location ids, so it says
  how many configured values it could not show, and it links to a location's
  form only for a viewer that form would let in.
  """

  use PhoenixKitLocations.LiveCase

  alias PhoenixKit.Users.{Permissions, Roles}
  alias PhoenixKitLocations.Test.Repo, as: TestRepo
  alias PhoenixKitLocations.Web.ProjectSitesLive

  @path "/admin/locations/__test__/project-sites"

  defp mount_tab(conn, scope, config) do
    conn
    |> Plug.Test.init_test_session(%{
      "phoenix_kit_test_scope" => scope,
      "config" => %{"location_uuids" => config}
    })
    |> live(@path)
  end

  describe "configured values" do
    test "values that are not ids, or name missing locations, are counted", %{conn: conn} do
      location = fixture_location(%{name: "Harbour depot"})
      config = "#{location.uuid}, Main office, #{Ecto.UUID.generate()}"

      {:ok, view, html} = mount_tab(conn, fake_scope(), config)
      assert html =~ "Harbour depot"
      assert render(view |> element("#sites-malformed-config")) =~ "1 configured value is not"
      assert render(view |> element("#sites-missing-config")) =~ "1 configured location could not"
    end

    test "an all-invalid value is not read as an empty config", %{conn: conn} do
      {:ok, view, html} = mount_tab(conn, fake_scope(), "Main office")
      refute html =~ "No sites linked to this project yet."
      assert html =~ "None of the configured locations can be shown."
      assert render(view |> element("#sites-malformed-config")) =~ "1 configured value"
      refute has_element?(view, "#sites-missing-config")
    end

    test "16 characters of text are not read as a raw binary uuid", %{conn: conn} do
      {:ok, view, _html} = mount_tab(conn, fake_scope(), "main-warehouse-1")
      assert has_element?(view, "#sites-malformed-config")
      refute has_element?(view, "#sites-missing-config")
    end

    test "a location configured twice is shown, and counted, once", %{conn: conn} do
      location = fixture_location(%{name: "Harbour depot"})
      gone = Ecto.UUID.generate()
      config = Enum.join([location.uuid, String.upcase(location.uuid), gone, gone], ",")

      {:ok, view, html} = mount_tab(conn, fake_scope(), config)
      assert [_before, _after] = String.split(html, "Harbour depot")
      assert render(view |> element("#sites-missing-config")) =~ "1 configured location could not"
    end

    test "a blank config reports nothing invalid", %{conn: conn} do
      {:ok, view, html} = mount_tab(conn, fake_scope(), " , ")
      assert html =~ "No sites linked to this project yet."
      refute has_element?(view, "#sites-malformed-config")
      refute has_element?(view, "#sites-missing-config")
    end
  end

  describe "Open location" do
    test "shown to a site-wide manager", %{conn: conn} do
      location = fixture_location()
      {:ok, view, _html} = mount_tab(conn, fake_scope(), location.uuid)
      assert has_element?(view, ~s(a[href$="/#{location.uuid}/edit"]))
    end

    test "an owner-scoped viewer gets it only for a location they own", %{conn: conn} do
      user = fixture_user()
      own = owned_location(user, "Mine")
      foreign = owned_location(fixture_user(), "Theirs")
      scope = fake_scope(user_uuid: user.uuid, email: user.email, permissions: ["locations"])

      {:ok, view, html} = mount_tab(conn, scope, "#{own.uuid},#{foreign.uuid}")
      assert html =~ "Theirs"
      assert has_element?(view, ~s(a[href$="/#{own.uuid}/edit"]))
      refute has_element?(view, ~s(a[href$="/#{foreign.uuid}/edit"]))
    end

    test "the hub's session viewer without the locations permission gets none", %{conn: conn} do
      location = fixture_location(%{name: "Harbour depot"})
      viewer = fixture_user()

      {:ok, view, html} =
        live_isolated(conn, ProjectSitesLive,
          session: %{
            "config" => %{"location_uuids" => location.uuid},
            "current_user_uuid" => viewer.uuid
          }
        )

      assert html =~ "Harbour depot"
      refute has_element?(view, ~s(a[href$="/#{location.uuid}/edit"]))
    end
  end

  describe "the hub's session viewer" do
    setup do
      # Permissions come from the DB here, not from a fake scope.
      user = fixture_user()
      {:ok, role} = Roles.create_role(%{name: "Site manager"})
      {:ok, _} = Permissions.grant_permission(role.uuid, "locations")
      {:ok, _} = Permissions.grant_permission(role.uuid, "locations.manage_all")
      {:ok, _} = Roles.assign_role(user, role.name)
      %{user: user, location: fixture_location(%{name: "Harbour depot"})}
    end

    test "opens a location the form would let them open", ctx do
      assert has_element?(session_tab(ctx), ~s(a[href$="/#{ctx.location.uuid}/edit"]))
    end

    test "counts as nobody once deactivated", ctx do
      ctx.user |> Ecto.Changeset.change(is_active: false) |> TestRepo.update!()

      view = session_tab(ctx)
      assert render(view) =~ "Harbour depot"
      refute has_element?(view, ~s(a[href$="/#{ctx.location.uuid}/edit"]))
    end

    defp session_tab(%{conn: conn, user: user, location: location}) do
      {:ok, view, _html} =
        live_isolated(conn, ProjectSitesLive,
          session: %{
            "config" => %{"location_uuids" => location.uuid},
            "current_user_uuid" => user.uuid
          }
        )

      view
    end
  end

  # The owner is an option of `create_location/2`, not an attribute.
  defp owned_location(owner, name \\ nil) do
    {:ok, location} =
      PhoenixKitLocations.Locations.create_location(
        %{name: name || "Own #{System.unique_integer([:positive])}"},
        owner_uuid: owner.uuid
      )

    location
  end
end
