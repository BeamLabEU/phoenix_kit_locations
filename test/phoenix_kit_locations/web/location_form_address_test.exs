defmodule PhoenixKitLocations.Web.LocationFormAddressTest do
  @moduledoc """
  The address block: country first, then state, city and postal code that
  follow it (dropdowns where the library has data, free text elsewhere), with
  ISO codes stored for country and state.
  """
  use PhoenixKitLocations.LiveCase

  import Ecto.Query

  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Schemas.Location
  alias PhoenixKitLocations.Test.Repo

  defp change(view, location_params) do
    view |> form("#location-form", location: location_params) |> render_change()
  end

  # A row as it was saved before the dropdowns: typed text, past the changeset.
  defp legacy_location(attrs) do
    location = fixture_location(%{name: attrs.name})

    {1, _} =
      Repo.update_all(from(l in Location, where: l.uuid == ^location.uuid),
        set: attrs |> Map.delete(:name) |> Map.to_list()
      )

    location
  end

  test "the country is the first field of the address block", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/admin/locations/new")

    {country, _} = :binary.match(html, ~s(name="location[country]"))
    {line_1, _} = :binary.match(html, ~s(name="location[address_line_1]"))
    assert country < line_1
  end

  test "before a country is chosen state and city are plain text", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/locations/new")

    assert has_element?(view, ~s|select[name="location[country]"]|)
    assert has_element?(view, ~s|input[name="location[state]"]|)
    assert has_element?(view, ~s|input[name="location[city]"]|)
    refute has_element?(view, "#city-mode-toggle")
  end

  test "a country with data offers its regions, cities, and a custom city option",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/locations/new")

    html = change(view, %{"country" => "EE"})

    assert has_element?(view, ~s|select[name="location[state]"] option[value="37"]|)
    assert has_element?(view, ~s|select[name="location[city]"] option[value="Tallinn"]|)
    assert has_element?(view, ~s|select[name="location[city]"] option[value="__custom__"]|)
    assert html =~ "Region"
    assert has_element?(view, "#city-mode-toggle", "Enter a custom city")
  end

  test "the labels follow the country", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/locations/new")

    assert change(view, %{"country" => "EE"}) =~ "Postal Code"

    html = change(view, %{"country" => "US"})
    assert html =~ "ZIP Code"
    assert html =~ ~r/>\s*State\s*</
  end

  test "in the US the city list follows the state", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/locations/new")

    change(view, %{"country" => "US"})
    assert has_element?(view, ~s|select[name="location[city]"] option[value="Los Angeles"]|)

    change(view, %{"state" => "NY"})
    assert has_element?(view, ~s|select[name="location[city]"] option[value="New York"]|)
    refute has_element?(view, ~s|select[name="location[city]"] option[value="Los Angeles"]|)
  end

  test "a new state clears the city picked for the old one", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/locations/new")

    change(view, %{"country" => "US"})
    change(view, %{"state" => "NY"})
    change(view, %{"city" => "New York"})

    assert has_element?(
             view,
             ~s|select[name="location[city]"] option[selected][value="New York"]|
           )

    change(view, %{"state" => "CA"})
    refute has_element?(view, ~s|select[name="location[city]"] option[selected]|)
  end

  test "a new country clears the state and city", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/locations/new")

    change(view, %{"country" => "EE"})
    change(view, %{"state" => "37"})
    change(view, %{"city" => "Tallinn"})
    assert has_element?(view, ~s|select[name="location[state]"] option[selected][value="37"]|)
    assert has_element?(view, ~s|select[name="location[city]"] option[selected][value="Tallinn"]|)

    change(view, %{"country" => "FI"})
    refute has_element?(view, ~s|select[name="location[state]"] option[selected]|)
    refute has_element?(view, ~s|select[name="location[city]"] option[selected]|)
  end

  # The browser sends what the page shows. A Save or a keystroke fired before
  # the reply to a country/state change still carries the old controls: their
  # values, and the hidden inputs naming the country and state they were
  # rendered for. The server has already handled the change by then.
  describe "an event sent before the reply to a country or state change" do
    @stale_ee %{
      "country" => "FI",
      "state" => "37",
      "city" => "Tallinn",
      "rendered_country" => "EE",
      "rendered_state" => "37"
    }

    defp pick_tallinn(view) do
      change(view, %{"country" => "EE"})
      change(view, %{"state" => "37"})
      change(view, %{"city" => "Tallinn"})
    end

    test "save drops the previous country's state and city", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      pick_tallinn(view)
      change(view, %{"country" => "FI"})

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "Raced HQ"})
        |> render_submit(%{"location" => @stale_ee})

      assert %{country: "FI", state: nil, city: nil} =
               Locations.get_location_by(:name, "Raced HQ")
    end

    test "save drops them on an existing location", %{conn: conn} do
      location =
        fixture_location(%{name: "Moved HQ", country: "EE", state: "37", city: "Tallinn"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")
      change(view, %{"country" => "FI"})

      {:error, {:live_redirect, _}} =
        view |> form("#location-form") |> render_submit(%{"location" => @stale_ee})

      assert %{country: "FI", state: nil, city: nil} = Locations.get_location(location.uuid)
    end

    test "save drops the previous US state's city", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "US"})
      change(view, %{"state" => "NY"})
      change(view, %{"state" => "CA"})

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "West HQ"})
        |> render_submit(%{
          "location" => %{
            "city" => "New York",
            "rendered_country" => "US",
            "rendered_state" => "NY"
          }
        })

      assert %{country: "US", state: "CA", city: nil} =
               Locations.get_location_by(:name, "West HQ")
    end

    test "another field's change does not bring them back", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      pick_tallinn(view)
      change(view, %{"country" => "FI"})

      view
      |> form("#location-form", location: %{"address_line_1" => "1 Main St"})
      |> render_change(%{"location" => @stale_ee})

      refute has_element?(view, ~s|select[name="location[state]"] option[selected]|)
      refute has_element?(view, ~s|select[name="location[city]"] option[selected]|)
    end

    test "a state and city picked after the reply are saved", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      pick_tallinn(view)
      change(view, %{"country" => "US"})
      change(view, %{"state" => "NY"})
      change(view, %{"city" => "New York"})

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{"name" => "NY HQ"}) |> render_submit()

      assert %{country: "US", state: "NY", city: "New York"} =
               Locations.get_location_by(:name, "NY HQ")
    end
  end

  test "saving stores the country and state codes and the city name", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/locations/new")
    change(view, %{"country" => "EE"})
    change(view, %{"state" => "37"})

    {:error, {:live_redirect, _}} =
      view
      |> form("#location-form",
        location: %{"name" => "Tallinn HQ", "city" => "Tallinn", "address_line_1" => "1 Main St"}
      )
      |> render_submit()

    assert %{country: "EE", state: "37", city: "Tallinn"} =
             Locations.get_location_by(:name, "Tallinn HQ")
  end

  describe "rows saved before the dropdowns" do
    test "open on codes, and save them", %{conn: conn} do
      location =
        legacy_location(%{name: "Old HQ", country: "Estonia", state: "Harju", city: "Tallinn"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      assert has_element?(view, ~s|select[name="location[country]"] option[selected][value="EE"]|)
      assert has_element?(view, ~s|select[name="location[state]"] option[selected][value="37"]|)

      assert has_element?(
               view,
               ~s|select[name="location[city]"] option[selected][value="Tallinn"]|
             )

      {:error, {:live_redirect, _}} = view |> form("#location-form") |> render_submit()

      assert %{country: "EE", state: "37"} = Locations.get_location(location.uuid)
    end

    test "keep a country the library does not know, selected and editable", %{conn: conn} do
      location =
        legacy_location(%{name: "Odd HQ", country: "Atlantis", state: "Deep", city: "Poseidonis"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      assert has_element?(
               view,
               ~s|select[name="location[country]"] option[selected][value="Atlantis"]|
             )

      assert has_element?(view, ~s|input[name="location[state]"][value="Deep"]|)
      assert has_element?(view, ~s|input[name="location[city]"][value="Poseidonis"]|)

      {:error, {:live_redirect, _}} = view |> form("#location-form") |> render_submit()
      assert %{country: "Atlantis", state: "Deep"} = Locations.get_location(location.uuid)
    end

    test "open a city outside the list in custom text mode so it can be edited", %{conn: conn} do
      location = legacy_location(%{name: "Small HQ", country: "EE", city: "Kärdla"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      assert has_element?(view, ~s|input[name="location[city]"][value="Kärdla"]|)
      assert has_element?(view, "#city-mode-toggle", "Choose from list")

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"city" => "Kärdla linn"})
        |> render_submit()

      assert %{country: "EE", city: "Kärdla linn"} = Locations.get_location(location.uuid)
    end
  end

  describe "custom city entry" do
    test "clicking Enter a custom city switches to text input and saves the custom name",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})

      view |> element("#city-mode-toggle") |> render_click()

      assert has_element?(view, ~s|input[name="location[city]"]|)
      refute has_element?(view, ~s|select[name="location[city]"]|)
      assert has_element?(view, "#city-mode-toggle", "Choose from list")

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "Viimsi HQ", "city" => "Viimsi"})
        |> render_submit()

      assert %{country: "EE", city: "Viimsi"} = Locations.get_location_by(:name, "Viimsi HQ")
    end

    test "selecting Other (enter custom) from the dropdown switches to an empty text input",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})
      change(view, %{"city" => "__custom__"})

      assert has_element?(view, ~s|input[name="location[city]"]|)
      refute has_element?(view, ~s|input[name="location[city]"][value="__custom__"]|)
      assert has_element?(view, "#city-mode-toggle", "Choose from list")

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "Keila HQ", "city" => "Keila"})
        |> render_submit()

      assert %{country: "EE", city: "Keila"} = Locations.get_location_by(:name, "Keila HQ")
    end

    test "switching back to Choose from list keeps the city selectable",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})

      view |> element("#city-mode-toggle") |> render_click()
      change(view, %{"city" => "Viimsi"})

      # An unlisted city stays selectable as an extra option, like a legacy
      # country or state: the toggle swaps the control, never the value.
      view |> element("#city-mode-toggle") |> render_click()
      assert has_element?(view, ~s|select[name="location[city]"]|)

      assert has_element?(
               view,
               ~s|select[name="location[city]"] option[selected][value="Viimsi"]|
             )

      # Typing a listed city in custom mode and switching back keeps it selected.
      view |> element("#city-mode-toggle") |> render_click()
      change(view, %{"city" => "Tallinn"})

      view |> element("#city-mode-toggle") |> render_click()

      assert has_element?(
               view,
               ~s|select[name="location[city]"] option[selected][value="Tallinn"]|
             )
    end

    test "choosing the list and saving keeps a stored unlisted city", %{conn: conn} do
      location = legacy_location(%{name: "Small HQ", country: "EE", city: "Kärdla"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      assert has_element?(view, ~s|input[name="location[city]"][value="Kärdla"]|)
      assert has_element?(view, "#city-mode-toggle", "Choose from list")

      view |> element("#city-mode-toggle") |> render_click()

      assert has_element?(
               view,
               ~s|select[name="location[city]"] option[selected][value="Kärdla"]|
             )

      {:error, {:live_redirect, _}} = view |> form("#location-form") |> render_submit()

      assert %{city: "Kärdla"} = Locations.get_location(location.uuid)
    end

    test "changing country or US state resets custom city mode back to the dropdown",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "US"})
      change(view, %{"state" => "NY"})
      view |> element("#city-mode-toggle") |> render_click()
      change(view, %{"city" => "Ithaca"})
      assert has_element?(view, ~s|input[name="location[city]"][value="Ithaca"]|)

      change(view, %{"state" => "CA"})
      assert has_element?(view, ~s|select[name="location[city]"] option[value="Los Angeles"]|)
      refute has_element?(view, ~s|select[name="location[city]"] option[selected]|)

      view |> element("#city-mode-toggle") |> render_click()
      change(view, %{"city" => "Cupertino"})
      change(view, %{"country" => "EE"})

      assert has_element?(view, ~s|select[name="location[city]"] option[value="Tallinn"]|)
      refute has_element?(view, ~s|select[name="location[city]"] option[selected]|)
    end

    test "changing state in a country with country-wide cities preserves custom city mode",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})
      view |> element("#city-mode-toggle") |> render_click()
      change(view, %{"city" => "Viimsi"})

      change(view, %{"state" => "37"})
      assert has_element?(view, ~s|input[name="location[city]"][value="Viimsi"]|)
    end

    test "a validation error on submit preserves custom city mode and typed value",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})
      view |> element("#city-mode-toggle") |> render_click()

      rendered =
        view
        |> form("#location-form", location: %{"name" => "", "city" => "Viimsi"})
        |> render_submit()

      assert rendered =~ "can&#39;t be blank" or rendered =~ "can't be blank"
      assert has_element?(view, ~s|input[name="location[city]"][value="Viimsi"]|)
    end

    test "submitting the custom sentinel directly never saves it as a city name",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "Sentinel HQ", "city" => "__custom__"})
        |> render_submit()

      assert %{country: "EE", city: nil} = Locations.get_location_by(:name, "Sentinel HQ")
    end

    test "duplicate address warning works with a custom city", %{conn: conn} do
      fixture_location(%{
        name: "Existing Viimsi",
        address_line_1: "1 Randvere tee",
        city: "Viimsi",
        postal_code: "74001",
        country: "EE"
      })

      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})
      view |> element("#city-mode-toggle") |> render_click()

      change(view, %{
        "address_line_1" => "1 Randvere tee",
        "city" => "Viimsi",
        "postal_code" => "74001"
      })

      rendered = view |> element(~s|input[name="location[postal_code]"]|) |> render_blur()
      assert rendered =~ "Similar address found at: Existing Viimsi"
    end
  end

  describe "duplicate warning" do
    setup do
      fixture_location(%{
        name: "Existing HQ",
        address_line_1: "123 Main St",
        city: "Tallinn",
        postal_code: "10111",
        country: "EE"
      })

      :ok
    end

    defp blur_postal_code(view) do
      view |> element(~s|input[name="location[postal_code]"]|) |> render_blur()
    end

    test "names a location in the same country", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "EE"})

      change(view, %{
        "address_line_1" => "123 Main St",
        "city" => "Tallinn",
        "postal_code" => "10111"
      })

      assert blur_postal_code(view) =~ "Similar address found at: Existing HQ"
    end

    test "ignores the same street in another country", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")
      change(view, %{"country" => "FI"})

      change(view, %{
        "address_line_1" => "123 Main St",
        "city" => "Helsinki",
        "postal_code" => "10111"
      })

      refute blur_postal_code(view) =~ "Similar address found"
    end
  end
end
