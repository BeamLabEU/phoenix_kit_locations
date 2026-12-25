defmodule PhoenixKitLocations.LocationsTest do
  use PhoenixKitLocations.DataCase, async: true

  alias PhoenixKit.Modules.Storage
  alias PhoenixKit.Modules.Storage.File, as: StorageFile
  alias PhoenixKitLocations.Locations
  alias PhoenixKitLocations.Schemas.Location, as: LocationSchema
  alias PhoenixKitLocations.Schemas.LocationType
  alias PhoenixKitLocations.Schemas.LocationTypeAssignment
  alias PhoenixKitLocations.Spaces

  # ── Helpers ──────────────────────────────────────────────────────

  defp create_location_type(attrs \\ %{}) do
    {:ok, t} = Locations.create_location_type(Map.merge(%{name: "Test Type"}, attrs))
    t
  end

  defp create_location(attrs \\ %{}) do
    {:ok, l} = Locations.create_location(Map.merge(%{name: "Test Location"}, attrs))
    l
  end

  # `condition` is true when the table does not reference the file.
  defp unreferenced?(condition, uuids) do
    Repo.exists?(
      from(f in StorageFile,
        where: f.uuid in ^uuids,
        where: ^condition
      )
    )
  end

  defp storage_file(user, name) do
    Storage.create_file(%{
      original_file_name: name,
      file_name: name,
      mime_type: "image/jpeg",
      file_type: "image",
      ext: "jpg",
      file_checksum: "c-#{name}-#{System.unique_integer([:positive])}",
      user_file_checksum: "u-#{name}-#{System.unique_integer([:positive])}",
      size: 10,
      status: "active",
      user_uuid: user.uuid
    })
  end

  # ═══════════════════════════════════════════════════════════════════
  # Location Types
  # ═══════════════════════════════════════════════════════════════════

  describe "location types" do
    test "create_location_type/1 with valid attrs" do
      assert {:ok, t} = Locations.create_location_type(%{name: "Showroom"})
      assert t.name == "Showroom"
      assert t.status == "active"
    end

    test "create_location_type/1 requires name" do
      assert {:error, changeset} = Locations.create_location_type(%{})
      assert errors_on(changeset).name
    end

    test "list_location_types/0 returns all ordered by name" do
      create_location_type(%{name: "Zebra"})
      create_location_type(%{name: "Alpha"})
      types = Locations.list_location_types()
      assert length(types) == 2
      assert hd(types).name == "Alpha"
    end

    test "list_location_types/1 filters by status" do
      create_location_type(%{name: "Active", status: "active"})
      create_location_type(%{name: "Inactive", status: "inactive"})
      assert length(Locations.list_location_types(status: "active")) == 1
      assert length(Locations.list_location_types(status: "inactive")) == 1
    end

    test "get_location_type/1 returns type or nil" do
      t = create_location_type()
      assert Locations.get_location_type(t.uuid).uuid == t.uuid
      assert is_nil(Locations.get_location_type(Ecto.UUID.generate()))
    end

    test "update_location_type/2" do
      t = create_location_type()
      assert {:ok, updated} = Locations.update_location_type(t, %{name: "Updated"})
      assert updated.name == "Updated"
    end

    test "get_location_type/1 treats malformed UUIDs as missing" do
      assert is_nil(Locations.get_location_type("not-a-uuid"))
    end

    test "update_location_type/2 returns not-found for a deleted type, even without changes" do
      t = create_location_type()
      {:ok, _} = Locations.delete_location_type(t)

      assert {:error, :location_type_not_found} =
               Locations.update_location_type(t, %{name: "Updated"})

      assert {:error, :location_type_not_found} =
               Locations.update_location_type(t, %{name: t.name})
    end

    test "delete_location_type/1" do
      t = create_location_type()
      assert {:ok, _} = Locations.delete_location_type(t)
      assert is_nil(Locations.get_location_type(t.uuid))
    end

    test "change_location_type/2 returns changeset" do
      t = create_location_type()
      changeset = Locations.change_location_type(t, %{name: "Changed"})
      assert %Ecto.Changeset{} = changeset
    end

    test "get_location_type_by_name/1" do
      create_location_type(%{name: "Showroom"})
      assert Locations.get_location_type_by_name("Showroom").name == "Showroom"
      assert is_nil(Locations.get_location_type_by_name("Nonexistent"))
    end

    test "get_location_type_by_name/1 returns the first created of two same-named types" do
      _second = create_location_type(%{name: "Warehouse"})
      first = create_location_type(%{name: "Warehouse"})

      Repo.update_all(from(t in LocationType, where: t.uuid == ^first.uuid),
        set: [inserted_at: ~U[2020-01-01 00:00:00Z]]
      )

      assert Locations.get_location_type_by_name("Warehouse").uuid == first.uuid
    end

    test "count_location_types/0" do
      create_location_type(%{name: "A"})
      create_location_type(%{name: "B", status: "inactive"})
      assert Locations.count_location_types() == 2
      assert Locations.count_location_types(status: "active") == 1
    end
  end

  # ═══════════════════════════════════════════════════════════════════
  # Locations
  # ═══════════════════════════════════════════════════════════════════

  describe "locations" do
    test "create_location/1 with valid attrs" do
      assert {:ok, l} = Locations.create_location(%{name: "Main Office"})
      assert l.name == "Main Office"
      assert l.status == "active"
    end

    test "create_location/1 with full attrs" do
      assert {:ok, l} =
               Locations.create_location(%{
                 name: "HQ",
                 description: "Headquarters",
                 public_notes: "Ring bell twice",
                 address_line_1: "123 Main St",
                 address_line_2: "Suite 100",
                 city: "Springfield",
                 state: "IL",
                 postal_code: "62701",
                 country: "US",
                 phone: "+1 555 0100",
                 email: "hq@example.com",
                 website: "https://example.com",
                 notes: "Internal note",
                 features: %{"elevator" => true, "parking" => true}
               })

      assert l.address_line_1 == "123 Main St"
      assert l.features["elevator"] == true
    end

    test "create_location/1 requires name" do
      assert {:error, changeset} = Locations.create_location(%{})
      assert errors_on(changeset).name
    end

    test "create_location/1 validates email format" do
      assert {:error, changeset} = Locations.create_location(%{name: "Test", email: "bad"})
      assert errors_on(changeset).email
    end

    test "create_location/1 validates website format" do
      assert {:error, changeset} = Locations.create_location(%{name: "Test", website: "bad"})
      assert errors_on(changeset).website
    end

    test "list_locations/0 returns all with types preloaded" do
      create_location(%{name: "A"})
      create_location(%{name: "B"})
      locations = Locations.list_locations()
      assert length(locations) == 2
      # Types should be preloaded (empty list, not unloaded)
      assert hd(locations).location_types == []
    end

    test "list_locations/1 filters by status" do
      create_location(%{name: "Active", status: "active"})
      create_location(%{name: "Inactive", status: "inactive"})
      assert length(Locations.list_locations(status: "active")) == 1
    end

    test "list_locations/1 filters by type_uuid" do
      l1 = create_location(%{name: "A"})
      _l2 = create_location(%{name: "B"})
      t = create_location_type(%{name: "Showroom"})
      {:ok, _} = Locations.sync_location_types(l1.uuid, [t.uuid])

      results = Locations.list_locations(type_uuid: t.uuid)
      assert length(results) == 1
      assert hd(results).name == "A"
    end

    test "get_location_by/2" do
      create_location(%{name: "HQ", email: "hq@test.com"})
      assert Locations.get_location_by(:name, "HQ").name == "HQ"
      assert Locations.get_location_by(:email, "hq@test.com").email == "hq@test.com"
      assert is_nil(Locations.get_location_by(:name, "Nonexistent"))
    end

    test "get_location_by/2 returns the first created of several matches" do
      _second = create_location(%{name: "Office"})
      first = create_location(%{name: "Office"})

      Repo.update_all(from(l in LocationSchema, where: l.uuid == ^first.uuid),
        set: [inserted_at: ~U[2020-01-01 00:00:00Z]]
      )

      assert Locations.get_location_by(:name, "Office").uuid == first.uuid
    end

    test "get_location/1 treats a malformed uuid as missing" do
      assert Locations.get_location("not-a-uuid") == nil
    end

    test "count_locations/0" do
      create_location(%{name: "A"})
      create_location(%{name: "B", status: "inactive"})
      assert Locations.count_locations() == 2
      assert Locations.count_locations(status: "active") == 1
    end

    test "get_location/1 returns location with types or nil" do
      l = create_location()
      found = Locations.get_location(l.uuid)
      assert found.uuid == l.uuid
      assert found.location_types == []
      assert is_nil(Locations.get_location(Ecto.UUID.generate()))
    end

    test "a save keeps the folder stored since the form opened" do
      l = create_location()
      folder = Ecto.UUID.generate()

      # Another session claims the files folder after this form loaded `l`.
      Repo.update_all(from(r in LocationSchema, where: r.uuid == ^l.uuid),
        set: [data: %{"files_folder_uuid" => folder}]
      )

      assert {:ok, saved} = Locations.update_location(l, %{"name" => "Renamed", "data" => %{}})
      assert saved.data["files_folder_uuid"] == folder

      # Nor does a save that names another: the form's copy is from when it
      # opened, and every claim is written the moment it is made.
      stale = %{"files_folder_uuid" => Ecto.UUID.generate()}
      assert {:ok, saved} = Locations.update_location(saved, %{"data" => stale})
      assert saved.data["files_folder_uuid"] == folder
    end

    test "update_location/2" do
      l = create_location()
      assert {:ok, updated} = Locations.update_location(l, %{name: "Updated"})
      assert updated.name == "Updated"
    end

    test "preserve_photos keeps the locked gallery for atom-keyed data" do
      location = create_location()
      cover = Ecto.UUID.generate()
      extra = Ecto.UUID.generate()

      photos = %{
        "featured_image_uuid" => cover,
        "additional_photo_uuids" => [extra]
      }

      assert {:ok, _} = Locations.update_location(location, %{data: photos})

      assert {:ok, saved} =
               Locations.update_location(location, %{name: "Renamed", data: %{}},
                 preserve_photos: true
               )

      assert saved.name == "Renamed"
      assert saved.data["featured_image_uuid"] == cover
      assert saved.data["additional_photo_uuids"] == [extra]
    end

    test "file_references counts gallery photos and space covers, and ignores a bad gallery value" do
      user = fixture_user()
      location = create_location(%{name: "Referenced"})
      {:ok, cover} = storage_file(user, "cover.jpg")
      {:ok, extra} = storage_file(user, "extra.jpg")
      {:ok, loose} = storage_file(user, "loose.jpg")
      {:ok, space_cover} = storage_file(user, "space.jpg")

      assert {:ok, _} =
               Locations.update_location(location, %{
                 data: %{
                   "featured_image_uuid" => cover.uuid,
                   "additional_photo_uuids" => [extra.uuid]
                 }
               })

      {:ok, space} =
        Spaces.create_space(%{
          "location_uuid" => location.uuid,
          "kind" => "floor",
          "name" => "Floor"
        })

      assert {:ok, _} =
               Spaces.update_space(space, %{
                 "data" => %{"featured_image_uuid" => space_cover.uuid}
               })

      [{_, location_cond}, {_, space_cond}] = PhoenixKitLocations.file_references()

      refute unreferenced?(location_cond, [cover.uuid, extra.uuid])
      assert unreferenced?(location_cond, [loose.uuid])
      assert unreferenced?(location_cond, [space_cover.uuid])

      refute unreferenced?(space_cond, [space_cover.uuid])
      assert unreferenced?(space_cond, [loose.uuid, cover.uuid])

      assert {:ok, _} =
               Locations.update_location(location, %{
                 data: %{"additional_photo_uuids" => "not-an-array"}
               })

      assert unreferenced?(location_cond, [loose.uuid])
    end

    test "file_references counts the files in a location's and a space's files folder" do
      user = fixture_user()
      location = create_location(%{name: "With Files"})
      {:ok, folder} = Storage.create_folder(%{name: "location-#{location.uuid}"})
      {:ok, space_folder} = Storage.create_folder(%{name: "location-space-x"})
      {:ok, plan} = storage_file(user, "plan.jpg")
      {:ok, linked} = storage_file(user, "linked.jpg")
      {:ok, space_plan} = storage_file(user, "space-plan.jpg")
      {:ok, loose} = storage_file(user, "loose.jpg")

      Repo.update_all(from(f in StorageFile, where: f.uuid == ^plan.uuid),
        set: [folder_uuid: folder.uuid]
      )

      Repo.update_all(from(f in StorageFile, where: f.uuid == ^space_plan.uuid),
        set: [folder_uuid: space_folder.uuid]
      )

      Repo.insert!(%PhoenixKit.Modules.Storage.FolderLink{
        folder_uuid: folder.uuid,
        file_uuid: linked.uuid
      })

      assert {:ok, _} =
               Locations.update_location(location, %{data: %{"files_folder_uuid" => folder.uuid}})

      {:ok, space} =
        Spaces.create_space(%{
          "location_uuid" => location.uuid,
          "kind" => "floor",
          "name" => "Floor"
        })

      assert {:ok, _} =
               Spaces.update_space(space, %{"data" => %{"files_folder_uuid" => space_folder.uuid}})

      [{_, location_cond}, {_, space_cond}] = PhoenixKitLocations.file_references()

      refute unreferenced?(location_cond, [plan.uuid, linked.uuid])
      refute unreferenced?(space_cond, [space_plan.uuid])
      assert unreferenced?(location_cond, [loose.uuid])
      assert unreferenced?(space_cond, [loose.uuid])
    end

    test "update_location/3 on a location deleted since it was loaded returns :location_not_found" do
      l = create_location()
      assert {:ok, _} = Locations.delete_location(l)
      assert {:error, :location_not_found} = Locations.update_location(l, %{name: "Updated"})
    end

    test "delete_location/1" do
      l = create_location()
      assert {:ok, _} = Locations.delete_location(l)
      assert is_nil(Locations.get_location(l.uuid))
    end

    test "change_location/2 returns changeset" do
      l = create_location()
      changeset = Locations.change_location(l, %{name: "Changed"})
      assert %Ecto.Changeset{} = changeset
    end
  end

  # ═══════════════════════════════════════════════════════════════════
  # Location ↔ Type linking
  # ═══════════════════════════════════════════════════════════════════

  describe "location type linking" do
    test "sync_location_types/2 assigns types" do
      l = create_location()
      t1 = create_location_type(%{name: "Showroom"})
      t2 = create_location_type(%{name: "Storage"})

      assert {:ok, _} = Locations.sync_location_types(l.uuid, [t1.uuid, t2.uuid])
      assert MapSet.new(Locations.linked_type_uuids(l.uuid)) == MapSet.new([t1.uuid, t2.uuid])
    end

    test "sync_location_types/2 replaces existing assignments" do
      l = create_location()
      t1 = create_location_type(%{name: "Showroom"})
      t2 = create_location_type(%{name: "Storage"})
      t3 = create_location_type(%{name: "Office"})

      {:ok, _} = Locations.sync_location_types(l.uuid, [t1.uuid, t2.uuid])
      {:ok, _} = Locations.sync_location_types(l.uuid, [t3.uuid])

      assert Locations.linked_type_uuids(l.uuid) == [t3.uuid]
    end

    test "sync_location_types/2 assigns a repeated type once" do
      l = create_location()
      t = create_location_type()

      assert {:ok, :synced} = Locations.sync_location_types(l.uuid, [t.uuid, t.uuid])
      assert Locations.linked_type_uuids(l.uuid) == [t.uuid]
    end

    test "a second assignment of the same pair is a changeset error, not a raise" do
      l = create_location()
      t = create_location_type()
      attrs = %{location_uuid: l.uuid, location_type_uuid: t.uuid}

      insert = fn ->
        %LocationTypeAssignment{}
        |> LocationTypeAssignment.changeset(attrs)
        |> Repo.insert()
      end

      assert {:ok, _} = insert.()
      assert {:error, %Ecto.Changeset{valid?: false}} = insert.()
    end

    test "sync_location_types/2 with empty list removes all" do
      l = create_location()
      t1 = create_location_type(%{name: "Showroom"})
      {:ok, _} = Locations.sync_location_types(l.uuid, [t1.uuid])

      {:ok, _} = Locations.sync_location_types(l.uuid, [])
      assert Locations.linked_type_uuids(l.uuid) == []
    end

    test "linked_type_uuids/1 returns empty list for new location" do
      l = create_location()
      assert Locations.linked_type_uuids(l.uuid) == []
    end

    test "types are preloaded via get_location/1" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})
      {:ok, _} = Locations.sync_location_types(l.uuid, [t.uuid])

      found = Locations.get_location(l.uuid)
      assert length(found.location_types) == 1
      assert hd(found.location_types).name == "Showroom"
    end

    test "types are preloaded via list_locations/0" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})
      {:ok, _} = Locations.sync_location_types(l.uuid, [t.uuid])

      [found] = Locations.list_locations()
      assert length(found.location_types) == 1
    end

    test "deleting a type cascades to assignments" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})
      {:ok, _} = Locations.sync_location_types(l.uuid, [t.uuid])

      {:ok, _} = Locations.delete_location_type(t)
      assert Locations.linked_type_uuids(l.uuid) == []
    end

    test "deleting a location cascades to assignments" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})
      {:ok, _} = Locations.sync_location_types(l.uuid, [t.uuid])

      {:ok, _} = Locations.delete_location(l)
      # Type still exists, just no assignments
      assert Locations.get_location_type(t.uuid) != nil
    end

    test "linked_types/1 returns type structs" do
      l = create_location()
      t1 = create_location_type(%{name: "Showroom"})
      t2 = create_location_type(%{name: "Storage"})
      {:ok, _} = Locations.sync_location_types(l.uuid, [t1.uuid, t2.uuid])

      types = Locations.linked_types(l.uuid)
      assert length(types) == 2
      names = Enum.map(types, & &1.name)
      assert "Showroom" in names
      assert "Storage" in names
    end

    test "add_location_type/2 adds a single type" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})

      assert {:ok, _} = Locations.add_location_type(l.uuid, t.uuid)
      assert Locations.linked_type_uuids(l.uuid) == [t.uuid]
    end

    test "add_location_type/2 is idempotent" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})

      {:ok, _} = Locations.add_location_type(l.uuid, t.uuid)
      {:ok, _} = Locations.add_location_type(l.uuid, t.uuid)
      assert length(Locations.linked_type_uuids(l.uuid)) == 1
    end

    test "remove_location_type/2 removes a single type" do
      l = create_location()
      t1 = create_location_type(%{name: "Showroom"})
      t2 = create_location_type(%{name: "Storage"})
      {:ok, _} = Locations.sync_location_types(l.uuid, [t1.uuid, t2.uuid])

      {:ok, 1} = Locations.remove_location_type(l.uuid, t1.uuid)
      assert Locations.linked_type_uuids(l.uuid) == [t2.uuid]
    end

    test "remove_location_type/2 is no-op if not assigned" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})

      {:ok, 0} = Locations.remove_location_type(l.uuid, t.uuid)
    end

    test "has_type?/2" do
      l = create_location()
      t = create_location_type(%{name: "Showroom"})

      refute Locations.has_type?(l.uuid, t.uuid)
      {:ok, _} = Locations.add_location_type(l.uuid, t.uuid)
      assert Locations.has_type?(l.uuid, t.uuid)
    end
  end

  # ═══════════════════════════════════════════════════════════════════
  # Duplicate address detection
  # ═══════════════════════════════════════════════════════════════════

  describe "find_similar_addresses/4" do
    test "finds matching addresses (case insensitive)" do
      create_location(%{
        name: "Office A",
        address_line_1: "123 Main St",
        city: "Springfield",
        postal_code: "62701"
      })

      results = Locations.find_similar_addresses("123 main st", "springfield", "62701")
      assert length(results) == 1
      assert hd(results).name == "Office A"
    end

    test "returns empty when no match" do
      create_location(%{
        name: "Office A",
        address_line_1: "123 Main St",
        city: "Springfield",
        postal_code: "62701"
      })

      assert Locations.find_similar_addresses("456 Oak Ave", "Springfield", "62701") == []
    end

    test "excludes given uuid" do
      l =
        create_location(%{
          name: "Office A",
          address_line_1: "123 Main St",
          city: "Springfield",
          postal_code: "62701"
        })

      assert Locations.find_similar_addresses("123 Main St", "Springfield", "62701", l.uuid) == []
    end

    test "returns empty for blank address" do
      create_location(%{name: "Office A", address_line_1: "123 Main St"})

      assert Locations.find_similar_addresses("", "", "") == []
      assert Locations.find_similar_addresses(nil, nil, nil) == []
    end

    test "matches with whitespace differences" do
      create_location(%{name: "Office A", address_line_1: "  123 Main St  ", city: "Springfield"})

      results = Locations.find_similar_addresses("123 Main St", "Springfield", "")
      assert length(results) == 1
    end

    test "handles unicode input" do
      create_location(%{name: "Café", address_line_1: "Rue de l'Étoile", city: "Paris"})

      results = Locations.find_similar_addresses("Rue de l'Étoile", "Paris", "")
      assert length(results) == 1
    end

    # The "table missing" rescue test lives in
    # `test/destructive_rescue_test.exs` (async: false) — running it
    # alongside async tests deadlocks on the DROP TABLE.
  end

  # ═══════════════════════════════════════════════════════════════════
  # Validation edge cases
  # ═══════════════════════════════════════════════════════════════════

  describe "find_similar_addresses — country" do
    setup do
      create_location(%{
        name: "Tallinn Office",
        address_line_1: "1 Main St",
        city: "Tallinn",
        postal_code: "10111",
        country: "EE"
      })

      :ok
    end

    test "a different country is not a duplicate" do
      assert [] =
               Locations.find_similar_addresses("1 Main St", "Tallinn", "10111", nil,
                 country: "FI"
               )
    end

    test "the same country is, by code or by legacy name" do
      assert [%{name: "Tallinn Office"}] =
               Locations.find_similar_addresses("1 Main St", "Tallinn", "10111", nil,
                 country: "EE"
               )

      assert [%{name: "Tallinn Office"}] =
               Locations.find_similar_addresses("1 Main St", "Tallinn", "10111", nil,
                 country: "Estonia"
               )
    end

    test "a stored row without a country still counts, and so does an omitted country" do
      create_location(%{
        name: "Old Row",
        address_line_1: "9 Old Rd",
        city: "Tartu",
        postal_code: "50000"
      })

      assert [%{name: "Old Row"}] =
               Locations.find_similar_addresses("9 Old Rd", "Tartu", "50000", nil, country: "EE")

      assert [%{name: "Tallinn Office"}] =
               Locations.find_similar_addresses("1 Main St", "Tallinn", "10111")
    end
  end

  describe "country and state storage" do
    test "a country and state typed as names are stored as codes" do
      loc = create_location(%{name: "NY", country: "United States", state: "New York"})
      reloaded = Locations.get_location(loc.uuid)
      assert {reloaded.country, reloaded.state} == {"US", "NY"}
    end

    test "an update that touches neither leaves a stored legacy value alone" do
      {:ok, loc} = Locations.create_location(%{name: "Legacy", country: "Atlantis"})
      assert {:ok, updated} = Locations.update_location(loc, %{name: "Legacy 2"})
      assert updated.country == "Atlantis"
    end
  end

  describe "changeset validations" do
    test "rejects unknown status values" do
      {:error, cs} = Locations.create_location(%{name: "X", status: "bogus"})
      assert errors_on(cs).status
    end

    test "enforces name length limit" do
      {:error, cs} = Locations.create_location(%{name: String.duplicate("a", 300)})
      assert errors_on(cs).name
    end

    test "enforces description length limit" do
      {:error, cs} =
        Locations.create_location(%{
          name: "HQ",
          description: String.duplicate("d", 2100)
        })

      assert errors_on(cs).description
    end

    test "empty email is accepted (optional field)" do
      assert {:ok, _} = Locations.create_location(%{name: "HQ", email: ""})
    end

    test "empty website is accepted (optional field)" do
      assert {:ok, _} = Locations.create_location(%{name: "HQ", website: ""})
    end

    test "preserves Unicode round-trip in name + city + notes" do
      attrs = %{
        name: "東京本部 — Tōkyō HQ 🗼",
        city: "東京",
        country: "日本",
        public_notes: "ベルが壊れています — please knock loudly. Звонок не работает."
      }

      assert {:ok, loc} = Locations.create_location(attrs)
      reloaded = Locations.get_location(loc.uuid)

      assert reloaded.name == attrs.name
      assert reloaded.city == attrs.city
      # A country typed by name is stored as its ISO code.
      assert reloaded.country == "JP"
      assert reloaded.public_notes == attrs.public_notes
    end

    test "accepts SQL-metacharacter strings without crashing or escaping" do
      # Single quotes, semicolons, comment markers — Ecto's parameterised
      # queries treat these as data, not SQL syntax. Round-trip should
      # preserve byte-for-byte.
      payloads = [
        "Robert'); DROP TABLE phoenix_kit_locations; --",
        "Bob \" OR 1=1 --",
        "<script>alert('x')</script>",
        "\\u0000 NUL",
        "newline\nin\tname"
      ]

      for payload <- payloads do
        assert {:ok, loc} = Locations.create_location(%{name: payload})
        assert Locations.get_location(loc.uuid).name == payload
      end

      assert Locations.count_locations() >= length(payloads)
    end

    test "name >255 chars rejected with explicit length error" do
      {:error, cs} = Locations.create_location(%{name: String.duplicate("a", 256)})

      assert {:name, {_, [count: 255, validation: :length, kind: :max, type: :string]}} =
               Enum.find(cs.errors, fn {field, _} -> field == :name end)
    end

    test "phone >50 chars rejected" do
      {:error, cs} =
        Locations.create_location(%{name: "X", phone: String.duplicate("9", 51)})

      assert errors_on(cs).phone
    end

    test "very long postal_code rejected (>20)" do
      {:error, cs} =
        Locations.create_location(%{name: "X", postal_code: String.duplicate("0", 21)})

      assert errors_on(cs).postal_code
    end

    test "changeset on a struct with empty-string :email skips format validation" do
      # `cast/3` strips "" → nil for new params, so the only way to
      # exercise the `"" -> changeset` branch in `maybe_validate_email`
      # is to start with a struct whose `:email` field is already an
      # empty string and let `get_field/2` fall back to the data.
      changeset =
        LocationSchema.changeset(
          %LocationSchema{email: ""},
          %{name: "X"}
        )

      assert changeset.valid?
      refute changeset.errors[:email]
    end

    test "changeset on a struct with empty-string :website skips format validation" do
      changeset =
        LocationSchema.changeset(
          %LocationSchema{website: ""},
          %{name: "X"}
        )

      assert changeset.valid?
      refute changeset.errors[:website]
    end
  end

  # ═══════════════════════════════════════════════════════════════════
  # Public API surface
  # ═══════════════════════════════════════════════════════════════════

  describe "get_location_by/2 allowlist" do
    test "rejects fields outside the allowlist" do
      create_location(%{name: "HQ"})

      assert_raise FunctionClauseError, fn ->
        Locations.get_location_by(:notes, "anything")
      end
    end
  end

  describe "sync_location_types/3 semantics" do
    test "returns :unchanged when types didn't change" do
      l = create_location()
      t = create_location_type()

      {:ok, :synced} = Locations.sync_location_types(l.uuid, [t.uuid])
      assert {:ok, :unchanged} = Locations.sync_location_types(l.uuid, [t.uuid])
    end

    test "returns :synced when the set actually changes" do
      l = create_location()
      t1 = create_location_type(%{name: "A"})
      t2 = create_location_type(%{name: "B"})

      assert {:ok, :synced} = Locations.sync_location_types(l.uuid, [t1.uuid])
      assert {:ok, :synced} = Locations.sync_location_types(l.uuid, [t1.uuid, t2.uuid])
    end

    test "sync with nonexistent type_uuid rolls back and preserves existing assignments" do
      l = create_location()
      t = create_location_type(%{name: "Real"})

      # Establish a baseline assignment.
      {:ok, :synced} = Locations.sync_location_types(l.uuid, [t.uuid])
      assert Locations.linked_type_uuids(l.uuid) == [t.uuid]

      bogus = Ecto.UUID.generate()

      # The FK constraint surfaces as a clean `{:error,
      # :type_assignment_failed}` (LocationTypeAssignment.changeset/2
      # wires `assoc_constraint/2` for both FK fields, so an unknown
      # type_uuid comes back as a changeset error, the transaction
      # rolls back via `repo.rollback(:type_assignment_failed)`, and
      # the wrapper returns the rollback reason).
      assert {:error, :type_assignment_failed} =
               Locations.sync_location_types(l.uuid, [t.uuid, bogus])

      # Rollback verified: the original single assignment survives.
      assert Locations.linked_type_uuids(l.uuid) == [t.uuid]
    end

    test "sync with empty list clears all assignments" do
      l = create_location()
      t1 = create_location_type(%{name: "A"})
      t2 = create_location_type(%{name: "B"})

      {:ok, :synced} = Locations.sync_location_types(l.uuid, [t1.uuid, t2.uuid])
      assert length(Locations.linked_type_uuids(l.uuid)) == 2

      assert {:ok, :synced} = Locations.sync_location_types(l.uuid, [])
      assert Locations.linked_type_uuids(l.uuid) == []
    end
  end

  describe "find_similar_addresses — safety" do
    test "handles SQL metacharacters in input without crashing" do
      # Parametrised queries mean these are harmless, but the function
      # should still just return [] (no match).
      create_location(%{name: "X", address_line_1: "123 Main St", city: "SF"})

      assert [] = Locations.find_similar_addresses("'; DROP TABLE x; --", "SF", "")
      assert [] = Locations.find_similar_addresses("%%%", "SF", "")
      assert [] = Locations.find_similar_addresses("_", "SF", "")
    end

    test "limits to 5 results" do
      # Create 6 locations sharing the same address so the limit fires.
      for i <- 1..6 do
        create_location(%{
          name: "L#{i}",
          address_line_1: "100 Same St",
          city: "Limit City",
          postal_code: "111"
        })
      end

      results = Locations.find_similar_addresses("100 Same St", "Limit City", "111")
      assert length(results) == 5
    end
  end
end
