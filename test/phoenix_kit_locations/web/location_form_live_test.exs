defmodule PhoenixKitLocations.Web.LocationFormLiveTest do
  use PhoenixKitLocations.LiveCase

  alias PhoenixKit.Modules.Storage
  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Paths
  alias PhoenixKitLocations.Test.Repo

  describe "new form" do
    test "renders the New Location heading", %{conn: conn} do
      {:ok, view, html} = live(conn, "/admin/locations/new")
      # Title lives in the admin header as "Locations / New location".
      assert has_element?(view, ~s(#header-section[href="/admin/locations"]), "Locations")
      assert has_element?(view, "#header-title", "New location")
      refute html =~ "New Location"
      assert html =~ "Address"
      assert html =~ "Contact"
      assert html =~ "Features &amp; Amenities"
      # No persisted uuid yet, so the strip has no Structure tab.
      refute has_element?(view, "[role=tab]", "Structure")
      assert has_element?(view, "#location-tabs [phx-value-tab=basics]")
      assert has_element?(view, "[hidden] #location_email")
      refute has_element?(view, "[hidden] #location_country")
      view |> element("#location-tabs [phx-value-tab=details]") |> render_click()
      refute has_element?(view, "[hidden] #location_email")
      assert has_element?(view, "[hidden] #location_country")
      view |> element("#location-tabs [phx-value-tab=settings]") |> render_click()
      refute has_element?(view, "[hidden] #location_status")
    end

    test "submitting the form creates a location, redirects, and logs with actor_uuid",
         %{conn: conn} do
      scope = fake_scope()
      conn = put_test_scope(conn, scope)

      {:ok, view, _html} = live(conn, "/admin/locations/new")

      {:error, {:live_redirect, %{to: to}}} =
        view
        |> form("#location-form", location: %{"name" => "Fresh HQ", "city" => "Berlin"})
        |> render_submit()

      assert to == "/admin/locations"
      created = Locations.get_location_by(:name, "Fresh HQ")
      assert %{name: "Fresh HQ", city: "Berlin"} = created

      assert_activity_logged("location.created",
        resource_uuid: created.uuid,
        actor_uuid: scope.user.uuid
      )
    end

    test "submit with missing name shows validation error", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      rendered =
        view
        |> form("#location-form", location: %{"name" => ""})
        |> render_submit()

      assert rendered =~ "can&#39;t be blank" or rendered =~ "can't be blank"
    end

    test "invalid email produces field error on submit", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      rendered =
        view
        |> form("#location-form",
          location: %{"name" => "X", "email" => "bad"}
        )
        |> render_submit()

      assert rendered =~ "valid email"
    end
  end

  describe "edit form" do
    test "renders existing location values", %{conn: conn} do
      location = fixture_location(%{name: "Original", city: "Oldtown"})

      {:ok, view, html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      # "Locations / Original" — no record crumb (the list is its only page);
      # the tab reads "Edit Original".
      assert has_element?(view, "#header-section", "Locations")
      refute has_element?(view, ".header-crumb")
      assert has_element?(view, "#header-title", "Edit Original")
      assert has_element?(view, "#header-heading", "Original")
      assert html =~ "value=\"Oldtown\""
    end

    # A row written outside the changeset (an import, an older release) can
    # carry a blank name; neither the bar nor the tab reads "Edit " alone.
    test "a blank name is headed Untitled", %{conn: conn} do
      location = fixture_location(%{name: "Soon blank"})

      location
      |> Ecto.Changeset.change(name: "  ")
      |> Repo.update!()

      {:ok, view, _html} = live(conn, Paths.location_edit(location.uuid))

      assert has_element?(view, "#header-heading", "Untitled")
      assert has_element?(view, "#header-title", "Edit Untitled")
    end

    test "renders one tab strip, with Structure linking to its page", %{conn: conn} do
      location = fixture_location(%{name: "Has Tabs"})

      {:ok, view, html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      assert length(Regex.scan(~r/role="tablist"/, html)) == 1
      assert has_element?(view, "#location-tabs .tab-active", "Basics")
      assert has_element?(view, "#location-tabs [phx-value-tab=details]", "Details")
      assert has_element?(view, "#location-tabs [phx-value-tab=settings]", "Settings")

      assert has_element?(
               view,
               ~s(#location-tabs a[href="#{Paths.location_structure(location.uuid)}"]),
               "Structure"
             )
    end

    test "?tab= opens the form on that panel", %{conn: conn} do
      location = fixture_location(%{name: "Deep Link"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit?tab=settings")

      assert has_element?(view, "#location-tabs .tab-active", "Settings")
      refute has_element?(view, "[hidden] #location_status")

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit?tab=bogus")
      assert has_element?(view, "#location-tabs .tab-active", "Basics")
    end

    test "updating fields persists changes, redirects, and logs with actor_uuid",
         %{conn: conn} do
      location = fixture_location(%{name: "Original", city: "Oldtown"})
      scope = fake_scope()
      conn = put_test_scope(conn, scope)

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      {:error, {:live_redirect, %{to: to}}} =
        view
        |> form("#location-form",
          location: %{"name" => "Original", "city" => "Newcity"}
        )
        |> render_submit()

      assert to == "/admin/locations"
      assert %{city: "Newcity"} = Locations.get_location(location.uuid)

      assert_activity_logged("location.updated",
        resource_uuid: location.uuid,
        actor_uuid: scope.user.uuid
      )
    end

    test "edit with nonexistent UUID redirects to index with flash", %{conn: conn} do
      {:error, {:live_redirect, %{to: to, flash: flash}}} =
        live(conn, "/admin/locations/#{Ecto.UUID.generate()}/edit")

      assert to == "/admin/locations"
      assert flash["error"] =~ "Location not found"
    end
  end

  describe "type toggling" do
    test "clicking a type badge toggles it", %{conn: conn} do
      fixture_location_type(%{name: "Showroom"})
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      # Toggle "Showroom" on
      type = Locations.get_location_type_by_name("Showroom")

      render_click(view, "toggle_type", %{"uuid" => type.uuid})

      # Second toggle turns it off — both should not crash
      render_click(view, "toggle_type", %{"uuid" => type.uuid})

      assert Process.alive?(view.pid)
    end
  end

  describe "feature checkboxes" do
    test "are real form fields: checking then unchecking persists false", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      html =
        view
        |> form("#location-form", location: %{"features" => %{"wifi" => "true"}})
        |> render_change()

      assert html =~ ~r/id="location-feature-wifi"[^>]*checked/

      view
      |> form("#location-form", location: %{"features" => %{"wifi" => "false"}})
      |> render_change()

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "ToggledTwice"})
        |> render_submit()

      location = Locations.get_location_by(:name, "ToggledTwice")
      assert Map.get(location.features, "wifi") in [false, nil]
    end

    test "persist through save, and an unknown key is ignored", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form",
          location: %{
            "name" => "Feature HQ",
            "features" => %{"parking" => "true", "wifi" => "true"}
          }
        )
        |> render_submit(%{"location" => %{"features" => %{"bogus" => "true"}}})

      location = Locations.get_location_by(:name, "Feature HQ")
      assert location.features["parking"] == true
      assert location.features["wifi"] == true
      assert Map.get(location.features, "cctv", false) == false
      refute Map.has_key?(location.features, "bogus")
    end
  end

  describe "stored feature values" do
    # A features map written as strings (an import, an older client) must
    # render checked and survive a save that doesn't touch it.
    test "a stored \"true\" string renders checked and stays on after a save",
         %{conn: conn} do
      location = fixture_location(%{name: "StringFeatures"})

      {:ok, _} =
        Locations.update_location(location, %{
          "features" => %{"wifi" => "true", "cctv" => "false"}
        })

      {:ok, view, html} = live(conn, "/admin/locations/#{location.uuid}/edit")
      assert html =~ ~r/id="location-feature-wifi"[^>]*checked/
      refute html =~ ~r/id="location-feature-cctv"[^>]*checked/

      {:error, {:live_redirect, _}} =
        view |> form("#location-form", location: %{"name" => "StringFeatures"}) |> render_submit()

      features = Locations.get_location(location.uuid).features
      assert features["wifi"] == true
      assert features["cctv"] == false
    end
  end

  describe "status select binding" do
    test "save with status=inactive persists", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "Inactive HQ", "status" => "inactive"})
        |> render_submit()

      assert %{status: "inactive"} = Locations.get_location_by(:name, "Inactive HQ")
    end
  end

  describe "type toggling (state assertions)" do
    test "toggle on then off restores empty assignment set", %{conn: conn} do
      type = fixture_location_type(%{name: "TypeX"})
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      render_click(view, "toggle_type", %{"uuid" => type.uuid})
      render_click(view, "toggle_type", %{"uuid" => type.uuid})

      # After an even number of toggles we're back to no types
      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "NoType HQ"})
        |> render_submit()

      created = Locations.get_location_by(:name, "NoType HQ")
      assert Locations.linked_type_uuids(created.uuid) == []
    end

    test "toggle on + save persists the link", %{conn: conn} do
      type = fixture_location_type(%{name: "TypeOn"})
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      render_click(view, "toggle_type", %{"uuid" => type.uuid})

      {:error, {:live_redirect, _}} =
        view
        |> form("#location-form", location: %{"name" => "LinkedHQ"})
        |> render_submit()

      created = Locations.get_location_by(:name, "LinkedHQ")
      assert Locations.linked_type_uuids(created.uuid) == [type.uuid]
    end
  end

  describe "inline validation errors" do
    test "validate event with bad email surfaces error inline (before save)", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      rendered =
        view
        |> form("#location-form", location: %{"name" => "X", "email" => "not-an-email"})
        |> render_change()

      assert rendered =~ "must be a valid email address"
    end

    test "validate event with too-long name surfaces length error", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      rendered =
        view
        |> form("#location-form",
          location: %{"name" => String.duplicate("a", 300)}
        )
        |> render_change()

      assert rendered =~ "should be at most 255 character"
    end

    test "submit with blank name preserves user-typed city (changeset re-rendered)", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      rendered =
        view
        |> form("#location-form", location: %{"name" => "", "city" => "PreservedCity"})
        |> render_submit()

      # The city input still carries the user's value after the error
      assert rendered =~ ~s(value="PreservedCity")
    end
  end

  describe "phx-disable-with" do
    test "new-form submit button has phx-disable-with", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/admin/locations/new")
      assert html =~ ~s(phx-disable-with="Creating...")
    end

    test "edit-form submit button has phx-disable-with", %{conn: conn} do
      location = fixture_location(%{name: "X"})
      {:ok, _view, html} = live(conn, "/admin/locations/#{location.uuid}/edit")
      assert html =~ ~s(phx-disable-with="Saving...")
    end
  end

  describe "check_address / duplicate warning" do
    # Phoenix LV's `phx-blur` payload is `%{"key" => ..., "value" => ...}` —
    # NOT the form's serialized params. The handler reads from the changeset
    # (kept fresh by `phx-change="validate"`), so these tests seed the
    # changeset with a `render_change` first, then fire blur the same way a
    # real browser would.
    defp seed_address(view, address_line_1, city, postal_code) do
      view
      |> form("#location-form",
        location: %{
          "address_line_1" => address_line_1,
          "city" => city,
          "postal_code" => postal_code
        }
      )
      |> render_change()
    end

    defp blur_postal_code(view) do
      view
      |> element(~s|input[name="location[postal_code]"]|)
      |> render_blur()
    end

    test "fires warning when a matching address exists", %{conn: conn} do
      _existing =
        fixture_location(%{
          name: "Existing HQ",
          address_line_1: "123 Main St",
          city: "Springfield",
          postal_code: "62701"
        })

      {:ok, view, _html} = live(conn, "/admin/locations/new")

      seed_address(view, "123 Main St", "Springfield", "62701")
      rendered = blur_postal_code(view)

      assert rendered =~ "Similar address found at: Existing HQ"
    end

    test "no warning when no match", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      seed_address(view, "999 Nowhere Rd", "Anywhere", "00000")
      rendered = blur_postal_code(view)

      refute rendered =~ "Similar address found at"
    end

    test "warning survives an unrelated change and clears when the address changes",
         %{conn: conn} do
      _existing =
        fixture_location(%{
          name: "E",
          address_line_1: "12 Oak St",
          city: "C",
          postal_code: "99"
        })

      {:ok, view, _html} = live(conn, "/admin/locations/new")

      seed_address(view, "12 Oak St", "C", "99")
      warned = blur_postal_code(view)

      assert warned =~ "Similar address found at"

      kept =
        view
        |> form("#location-form", location: %{"name" => "New", "phone" => "555"})
        |> render_change()

      assert kept =~ "Similar address found at"

      cleared =
        view
        |> form("#location-form", location: %{"address_line_1" => "13 Oak St"})
        |> render_change()

      refute cleared =~ "Similar address found at"
    end

    test "editing only the street of a filled address is checked on its blur", %{conn: conn} do
      _existing =
        fixture_location(%{name: "Twin", address_line_1: "5 Elm St", city: "C", postal_code: "7"})

      location =
        fixture_location(%{name: "Mine", address_line_1: "4 Elm St", city: "C", postal_code: "7"})

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      view
      |> form("#location-form", location: %{"address_line_1" => "5 Elm St"})
      |> render_change()

      rendered = view |> element(~s|input[name="location[address_line_1]"]|) |> render_blur()

      assert rendered =~ "Similar address found at: Twin"
    end

    test "excludes self on edit (no warning when address matches own record)", %{conn: conn} do
      location =
        fixture_location(%{
          name: "Self",
          address_line_1: "77 Only St",
          city: "Onlytown",
          postal_code: "55"
        })

      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      # On :edit the loaded record already populates the changeset's data —
      # no need to re-seed via render_change before blur.
      rendered = blur_postal_code(view)

      refute rendered =~ "Similar address found at"
    end

    # Regression test for the bug the boss reported: "fill one field, click
    # into another, the first one clears." Root cause: `phx-blur` fires
    # `check_address` with payload `%{"key" => nil, "value" => "..."}`, but
    # the old handler pattern-matched on `%{"location" => params}`. With no
    # matching clause, the LV process crashed with FunctionClauseError,
    # auto-reconnected, and remounted the form — wiping every typed field.
    test "blur on an address field does not crash the LV and preserves typed fields",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      # User types a name and city, then blurs the address field. With the
      # old handler this triggered a FunctionClauseError → LV crash → reconnect.
      seed_address(view, "1 Reproduce Ave", "Reprocity", "00001")

      view
      |> form("#location-form",
        location: %{"name" => "RegressionHQ", "city" => "Reprocity"}
      )
      |> render_change()

      rendered = blur_postal_code(view)

      assert Process.alive?(view.pid), "blur on postal_code must not crash the LV"
      # Typed fields survive the blur (re-render uses up-to-date changeset).
      assert rendered =~ ~s(value="RegressionHQ")
      assert rendered =~ ~s(value="1 Reproduce Ave")
      assert rendered =~ ~s(value="Reprocity")
    end
  end

  describe "switch_language event" do
    test "switch_language event does not crash and rerenders", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      rendered = render_click(view, "switch_language", %{"lang" => "fr"})

      assert is_binary(rendered)
      # The form still renders after a language switch.
      assert has_element?(view, "#location-form")
    end
  end

  describe "update :error branch" do
    test "saving an edit with a too-long name re-renders with the validation error", %{
      conn: conn
    } do
      location = fixture_location(%{name: "Original"})
      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      rendered =
        view
        |> form("#location-form", location: %{"name" => String.duplicate("a", 300)})
        |> render_submit()

      assert rendered =~ "should be at most 255 character"
      # Record was not updated — original name preserved.
      assert Locations.get_location(location.uuid).name == "Original"
    end
  end

  describe "sync_types_and_redirect :error branch" do
    test "save redirects with warning flash when sync_location_types fails (FK violation)",
         %{conn: conn} do
      # A type deleted while the form is open leaves a stale
      # linked_type_uuids state: the save hits the FK assoc_constraint
      # inside sync_location_types and returns
      # {:error, :type_assignment_failed}. The LV's
      # `sync_types_and_redirect/3` `:error` clause flashes a warning
      # and redirects rather than crashing. (A forged toggle of an
      # unknown uuid can't reach this any more: `toggle_type` only
      # accepts the offered types.)
      location = fixture_location(%{name: "Stale"})
      type = fixture_location_type(%{name: "Soon Gone"})
      {:ok, view, _html} = live(conn, "/admin/locations/#{location.uuid}/edit")

      render_click(view, "toggle_type", %{"uuid" => type.uuid})
      {:ok, _} = Locations.delete_location_type(type)

      {:ok, _new_view, html} =
        view
        |> form("#location-form", location: %{"name" => "Stale"})
        |> render_submit()
        |> follow_redirect(conn, "/admin/locations")

      # Follow the live_redirect — the warning flash is replayed on
      # the index page via our flash-rendering test layout.
      assert html =~ "Saved but failed to update type assignments."
    end
  end

  describe "handle_info catch-all" do
    test "ignores unrelated messages without crashing", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/locations/new")

      send(view.pid, :unknown_msg_from_another_module)
      send(view.pid, {:something_we_dont_care_about, %{}})

      assert is_binary(render(view))
    end
  end

  describe "photo gallery" do
    test "a gallery photo is refused by the Files card's remove; a plain folder file is trashed",
         %{conn: conn} do
      user = fixture_user()
      n = System.unique_integer([:positive])
      {:ok, folder} = Storage.create_folder(%{name: "form-gallery-#{n}"})
      {:ok, photo} = create_file(folder, user, "photo-#{n}.jpg")
      {:ok, plan} = create_file(folder, user, "plan-#{n}.pdf", "application/pdf", "pdf")

      location =
        fixture_location(%{
          name: "Gallery HQ",
          data: %{
            "files_folder_uuid" => folder.uuid,
            "featured_image_uuid" => photo.uuid,
            "additional_photo_uuids" => []
          }
        })

      {:ok, view, _html} = live(conn, Paths.location_edit(location.uuid))

      # The photo is staged in @photos, so remove_file is ignored outright:
      # it stays attached and active (the gallery owns its removal).
      render_click(view, "remove_file", %{"scope" => "location", "uuid" => photo.uuid})
      assert %{status: "active", folder_uuid: folder_uuid} = Storage.get_file(photo.uuid)
      assert folder_uuid == folder.uuid

      # A non-gallery file in the same folder is removed as before.
      render_click(view, "remove_file", %{"scope" => "location", "uuid" => plan.uuid})
      assert %{status: "trashed"} = Storage.get_file(plan.uuid)
    end

    test "removing a photo from the gallery does not let the files card trash it", %{conn: conn} do
      user = fixture_user()
      n = System.unique_integer([:positive])
      {:ok, folder} = Storage.create_folder(%{name: "form-gallery-keep-#{n}"})
      {:ok, photo} = create_file(folder, user, "keep-#{n}.jpg")

      location =
        fixture_location(%{
          name: "Keep Cover",
          data: %{
            "files_folder_uuid" => folder.uuid,
            "featured_image_uuid" => photo.uuid,
            "additional_photo_uuids" => []
          }
        })

      {:ok, view, _html} = live(conn, Paths.location_edit(location.uuid))

      send(
        view.pid,
        {PhoenixKitWeb.Components.MediaGallery, "location-photos", {:changed, []}}
      )

      render(view)
      render_click(view, "remove_file", %{"scope" => "location", "uuid" => photo.uuid})

      assert %{status: "active", folder_uuid: folder_uuid} = Storage.get_file(photo.uuid)
      assert folder_uuid == folder.uuid
    end

    test "a gallery change keeps only real file uuids", %{conn: conn} do
      user = fixture_user()
      n = System.unique_integer([:positive])
      {:ok, folder} = Storage.create_folder(%{name: "form-gallery-uuid-#{n}"})
      {:ok, photo} = create_file(folder, user, "real-#{n}.jpg")

      location =
        fixture_location(%{
          name: "Uuid Gallery",
          data: %{"files_folder_uuid" => folder.uuid}
        })

      {:ok, view, _html} = live(conn, Paths.location_edit(location.uuid))

      send(view.pid, {
        PhoenixKitWeb.Components.MediaGallery,
        "location-photos",
        {:changed, ["not-a-uuid", photo.uuid, photo.uuid]}
      })

      assert {:error, {:live_redirect, _}} = view |> form("#location-form") |> render_submit()

      saved = Locations.get_location(location.uuid)
      assert saved.data["featured_image_uuid"] == photo.uuid
      refute Map.has_key?(saved.data, "additional_photo_uuids")
    end
  end

  defp create_file(folder, user, name, mime \\ "image/jpeg", ext \\ "jpg") do
    Storage.create_file(%{
      original_file_name: name,
      file_name: name,
      mime_type: mime,
      file_type: if(ext == "jpg", do: "image", else: "document"),
      ext: ext,
      file_checksum: "c-#{name}",
      user_file_checksum: "u-#{name}",
      size: 10,
      status: "active",
      user_uuid: user.uuid,
      folder_uuid: folder.uuid
    })
  end
end
