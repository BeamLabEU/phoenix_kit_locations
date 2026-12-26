defmodule PhoenixKitLocations.Web.LocationFormHintsTest do
  @moduledoc """
  What the location form tells its user about data it holds but cannot
  otherwise show: coordinates the geocoder did not confirm for the current
  address, linked types that were switched off, and the location's id.
  """

  use PhoenixKitLocations.LiveCase

  alias PhoenixKitLocations.Geocoding
  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Test.Repo

  defp edit_path(location), do: "/admin/locations/#{location.uuid}/edit"

  describe "coordinates after a geocode miss" do
    test "the form flags coordinates the geocoder could not confirm for this address",
         %{conn: conn} do
      location =
        fixture_location(%{
          address_line_1: "Nowhere street 1",
          city: "Atlantis",
          latitude: "59.437",
          longitude: "24.7536"
        })

      {:ok, _view, html} = live(conn, edit_path(location))
      refute html =~ "coordinates-unverified"

      location
      |> Ecto.Changeset.change(geocode_miss: Geocoding.address_fingerprint(location))
      |> Repo.update!()

      {:ok, view, _html} = live(conn, edit_path(location))
      assert has_element?(view, "#coordinates-unverified")
    end

    test "a miss remembered for an earlier address, or no coordinates, shows nothing",
         %{conn: conn} do
      located = fixture_location(%{city: "Tartu", latitude: "1", longitude: "2"})
      located |> Ecto.Changeset.change(geocode_miss: "an-older-address") |> Repo.update!()

      {:ok, view, _html} = live(conn, edit_path(located))
      refute has_element?(view, "#coordinates-unverified")

      blank = fixture_location(%{city: "Atlantis"})

      blank
      |> Ecto.Changeset.change(geocode_miss: Geocoding.address_fingerprint(blank))
      |> Repo.update!()

      {:ok, view, _html} = live(conn, edit_path(blank))
      refute has_element?(view, "#coordinates-unverified")
    end
  end

  describe "inactive linked types" do
    test "a linked inactive type shows as a chip marked inactive and can be removed",
         %{conn: conn} do
      location = fixture_location()
      retired = fixture_location_type(%{name: "Retired kind", status: "inactive"})
      _unlinked = fixture_location_type(%{name: "Unused retired", status: "inactive"})
      {:ok, _} = Locations.sync_location_types(location.uuid, [retired.uuid])

      {:ok, view, html} = live(conn, edit_path(location))
      assert html =~ "Retired kind"
      assert html =~ "(inactive)"
      refute html =~ "Unused retired"

      render_click(view, "toggle_type", %{"uuid" => retired.uuid})

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{}) |> render_submit()

      assert Locations.linked_type_uuids(location.uuid) == []
    end
  end

  describe "location id" do
    test "a site-wide manager sees the id to copy into a project's Sites config",
         %{conn: conn} do
      location = fixture_location()
      {:ok, view, _html} = live(conn, edit_path(location))

      assert has_element?(view, ~s(#location-id-value[value="#{location.uuid}"]))
      assert has_element?(view, "#location-id-copy[phx-hook=CopyToClipboard]")
    end

    test "an owner-scoped user and the new form show no id", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      refute has_element?(view, "#location-id-value")

      user = fixture_user()
      location = owned_location(user)

      conn =
        put_test_scope(
          conn,
          fake_scope(user_uuid: user.uuid, email: user.email, permissions: ["locations"])
        )

      {:ok, view, _html} = live(conn, edit_path(location))
      refute has_element?(view, "#location-id-value")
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
