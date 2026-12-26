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
end
