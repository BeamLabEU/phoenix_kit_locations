defmodule PhoenixKitLocations.Web.LocationTypeFormLiveTest do
  use PhoenixKitLocations.LiveCase

  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Test.Repo

  describe "new form" do
    test "puts Locations / Types / New type in the admin header, not the body", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/types/new")

      assert has_element?(view, ~s(#header-section[href="/admin/locations"]), "Locations")
      assert has_element?(view, ~s(.header-crumb[href="/admin/locations/types"]), "Types")
      assert has_element?(view, "#header-title", "New type")
      refute render(view) =~ "New Location Type"
    end

    test "submitting the form creates a type, redirects, and logs with actor_uuid",
         %{conn: conn} do
      scope = fake_scope()
      conn = put_test_scope(conn, scope)

      {:ok, view, _html} = live(conn, "/admin/locations/types/new")

      {:error, {:live_redirect, %{to: to}}} =
        view
        |> form("#location-type-form", location_type: %{"name" => "Warehouse"})
        |> render_submit()

      assert to == "/admin/locations/types"
      created = Locations.get_location_type_by_name("Warehouse")
      assert created

      assert_activity_logged("location_type.created",
        resource_uuid: created.uuid,
        actor_uuid: scope.user.uuid
      )
    end

    test "submit with blank name shows validation error", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/types/new")

      rendered =
        view
        |> form("#location-type-form", location_type: %{"name" => ""})
        |> render_submit()

      assert rendered =~ "can&#39;t be blank" or rendered =~ "can't be blank"
    end
  end

  describe "edit form" do
    test "renders existing type values", %{conn: conn} do
      type = fixture_location_type(%{name: "Original"})

      {:ok, view, html} = live(conn, "/admin/locations/types/#{type.uuid}/edit")

      # "Locations / Types / Original" — no record crumb; the tab reads
      # "Edit Original".
      assert has_element?(view, ~s(a.header-crumb[href="/admin/locations/types"]), "Types")
      refute has_element?(view, "span.header-crumb")
      assert has_element?(view, "#header-title", "Edit Original")
      assert has_element?(view, "#header-heading", "Original")
      assert html =~ ~s(value="Original")
    end

    test "a blank name is headed Untitled", %{conn: conn} do
      type = fixture_location_type(%{name: "Soon blank"})

      type
      |> Ecto.Changeset.change(name: "")
      |> Repo.update!()

      {:ok, view, _html} = live(conn, "/admin/locations/types/#{type.uuid}/edit")

      assert has_element?(view, "#header-heading", "Untitled")
      assert has_element?(view, "#header-title", "Edit Untitled")
    end

    test "updating name persists the change", %{conn: conn} do
      type = fixture_location_type(%{name: "Original"})

      {:ok, view, _html} = live(conn, "/admin/locations/types/#{type.uuid}/edit")

      {:error, {:live_redirect, %{to: to}}} =
        view
        |> form("#location-type-form", location_type: %{"name" => "Renamed"})
        |> render_submit()

      assert to == "/admin/locations/types"
      assert %{name: "Renamed"} = Locations.get_location_type(type.uuid)
    end

    test "edit with nonexistent UUID redirects with flash", %{conn: conn} do
      {:error, {:live_redirect, %{to: to, flash: flash}}} =
        live(conn, "/admin/locations/types/#{Ecto.UUID.generate()}/edit")

      assert to == "/admin/locations/types"
      assert flash["error"] =~ "Location type not found"
    end

    test "edit with malformed UUID redirects with flash", %{conn: conn} do
      {:error, {:live_redirect, %{to: to, flash: flash}}} =
        live(conn, "/admin/locations/types/not-a-uuid/edit")

      assert to == "/admin/locations/types"
      assert flash["error"] =~ "Location type not found"
    end

    test "saving a type deleted since mount redirects with a not-found error", %{conn: conn} do
      type = fixture_location_type(%{name: "Original"})
      {:ok, view, _html} = live(conn, "/admin/locations/types/#{type.uuid}/edit")
      {:ok, _} = Locations.delete_location_type(type)

      result =
        view
        |> form("#location-type-form", location_type: %{"name" => "Renamed"})
        |> render_submit()

      {:ok, _view, html} = follow_redirect(result, conn, "/admin/locations/types")
      assert html =~ "Location type not found"
      assert is_nil(Locations.get_location_type(type.uuid))
    end
  end

  describe "inline validation errors" do
    test "validate with blank name shows error before save", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/types/new")

      rendered =
        view
        |> form("#location-type-form", location_type: %{"name" => ""})
        |> render_change()

      assert rendered =~ "can&#39;t be blank" or rendered =~ "can't be blank"
    end
  end

  describe "status select binding" do
    test "save with status=inactive persists", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/types/new")

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-type-form",
          location_type: %{"name" => "InactiveType", "status" => "inactive"}
        )
        |> render_submit()

      assert %{status: "inactive"} = Locations.get_location_type_by_name("InactiveType")
    end
  end

  describe "phx-disable-with" do
    test "new-form submit button has phx-disable-with", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/admin/locations/types/new")
      assert html =~ ~s(phx-disable-with="Creating...")
    end

    test "edit-form submit button has phx-disable-with", %{conn: conn} do
      type = fixture_location_type(%{name: "X"})
      {:ok, _view, html} = live(conn, "/admin/locations/types/#{type.uuid}/edit")
      assert html =~ ~s(phx-disable-with="Saving...")
    end
  end

  describe "switch_language event" do
    test "switch_language event does not crash and rerenders", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/types/new")

      rendered = render_click(view, "switch_language", %{"lang" => "fr"})

      assert is_binary(rendered)
      assert has_element?(view, "#location-type-form")
    end
  end

  describe "update :error branch" do
    test "saving an edit with a too-long name re-renders with the validation error", %{
      conn: conn
    } do
      type = fixture_location_type(%{name: "Original"})
      {:ok, view, _html} = live(conn, "/admin/locations/types/#{type.uuid}/edit")

      rendered =
        view
        |> form("#location-type-form", location_type: %{"name" => String.duplicate("a", 300)})
        |> render_submit()

      assert rendered =~ "should be at most 255 character"
      assert Locations.get_location_type(type.uuid).name == "Original"
    end
  end

  describe "handle_info catch-all" do
    test "ignores unrelated messages without crashing", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/types/new")

      send(view.pid, :unknown_msg_from_another_module)
      send(view.pid, {:something_we_dont_care_about, %{}})

      assert is_binary(render(view))
    end
  end
end
