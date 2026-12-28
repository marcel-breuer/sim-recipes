import Foundation
import ImageIO
import SwiftUI
import UIKit
import XCTest
@testable import SimRecipes

final class SimRecipesTests: XCTestCase {
    func testRecipeCommentTransportPreservesAuthorAndDeletionPermission() throws {
        let comment = RecipeCommentTransport(
            id: "comment-1",
            body: "A thoughtful comment.",
            author: RecipeCommentAuthorTransport(id: "user-1", name: "Marcel"),
            canDelete: true,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        XCTAssertEqual(
            try JSONDecoder().decode(RecipeCommentTransport.self, from: JSONEncoder().encode(comment)),
            comment
        )
    }

    func testModerationServiceSupportsCommentReportsAndUserBlocks() async throws {
        let report = ModerationReportTransport(
            id: "report-1",
            reportableType: "comment",
            reportableID: "comment-1",
            reason: "objectionable_content",
            details: nil,
            status: "pending",
            resolution: nil
        )
        let client = StubAPIClient(responses: [
            APIResponse(data: report),
            APIResponse(data: ModerationActionResponse(blocked: true))
        ])
        let service = ModerationService(apiClient: client)

        try await service.reportComment(id: "comment-1")
        try await service.blockUser(id: "user-1")

        XCTAssertEqual(client.requests, ["comments/comment-1/reports", "users/user-1/block"])
    }

    func testOnboardingOffersSupportedCameraAndInterestChoices() {
        XCTAssertEqual(OnboardingInterest.allCases.count, 5)
        XCTAssertTrue(OnboardingInterest.allCases.contains(.street))
        XCTAssertTrue(OnboardingInterest.allCases.contains(.everyday))
    }

    func testCameraKitMappingRejectsTwoRecipesAssignedToTheSameSlot() {
        XCTAssertTrue(CameraKitMappingValidator.hasUniqueSlots(["recipe-1": .c1, "recipe-2": .c2]))
        XCTAssertFalse(CameraKitMappingValidator.hasUniqueSlots(["recipe-1": .c1, "recipe-2": .c1]))
    }

    func testCameraKitOnlyOffersSlotsReportedByConnectedCamera() {
        XCTAssertEqual(
            CameraKitMappingValidator.selectableSlots(from: [.c2, .c4]),
            [.c2, .c4]
        )
        XCTAssertTrue(CameraKitMappingValidator.selectableSlots(from: []).isEmpty)
    }

    func testCameraCapabilitiesCanBeReadFromLocalCache() throws {
        let suiteName = "CameraCapabilityLocalStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = CameraCapabilityLocalStore(defaults: defaults)
        let camera = SupportedCameraTransport(
            id: "camera-1",
            manufacturer: "Fujifilm",
            name: "X-S20",
            slug: "fujifilm-x-s20",
            capabilities: []
        )

        try store.save([camera])

        XCTAssertEqual(try store.cameras(), [camera])
    }

    func testAPIContractUsesVersionedCorePaths() {
        XCTAssertEqual(APIContract.version, "v1")
        XCTAssertEqual(APIContract.health, "health")
        XCTAssertEqual(APIContract.authApple, "auth/apple")
        XCTAssertEqual(APIContract.cameras, "cameras")
        XCTAssertEqual(APIContract.categories, "categories")
        XCTAssertEqual(APIContract.recipes, "recipes")
    }

    func testRecipeImagePreparerResizesAndCompressesImagesForUpload() throws {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 6000, height: 3000)).image { _ in
            UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 6000, height: 3000))
        }
        let sourceData = try XCTUnwrap(source.jpegData(compressionQuality: 1))

        let prepared = try RecipeImagePreparer.prepare(sourceData, filename: "camera-original.heic")
        let preparedImage = try XCTUnwrap(UIImage(data: prepared.data))

        XCTAssertEqual(prepared.mimeType, "image/jpeg")
        XCTAssertEqual(prepared.filename, "camera-original.jpg")
        XCTAssertLessThanOrEqual(prepared.data.count, RecipeImagePreparer.maxUploadBytes)
        XCTAssertLessThanOrEqual(
            max(preparedImage.size.width * preparedImage.scale, preparedImage.size.height * preparedImage.scale),
            RecipeImagePreparer.maxPixelDimension
        )
    }

    func testRootTabsExposeCoreProductSections() {
        XCTAssertEqual(
            AppTab.allCases,
            [.explore, .library, .create, .profile]
        )
    }

    func testImageCachePersistsAndRemovesRecipeImages() async throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SimRecipesTests-\(UUID().uuidString)", isDirectory: true)
        let cache = ImageCache(directoryURL: directoryURL)
        let data = Data([1, 2, 3])

        let cachedURL = try await cache.store(data, recipeID: "recipe-1", imageID: "image-1")

        XCTAssertEqual(try Data(contentsOf: cachedURL), data)
        let storedURL = await cache.cachedURL(recipeID: "recipe-1", imageID: "image-1")
        XCTAssertEqual(storedURL, cachedURL)

        try await cache.remove(recipeID: "recipe-1")

        let removedURL = await cache.cachedURL(recipeID: "recipe-1", imageID: "image-1")
        XCTAssertNil(removedURL)
    }

    func testAPIRequestResolvesRelativeAPIPathAndQuery() throws {
        let request = APIRequest(
            method: .get,
            path: "recipes/recipe-1",
            queryItems: [URLQueryItem(name: "include", value: "settings")]
        )

        let url = try request.url(relativeTo: URL(string: "https://api.example.test/api/v1")!)

        XCTAssertEqual(
            url.absoluteString,
            "https://api.example.test/api/v1/recipes/recipe-1?include=settings"
        )
    }

    func testRecipeTransportCodableRoundTrip() throws {
        let recipe = RecipeTransport(
            id: "recipe-1",
            name: "Soft Chrome",
            description: "A muted everyday recipe.",
            styleRecommendation: "Everyday street photography",
            cameraModelID: "fujifilm-x-s20",
            lens: "23mm prime",
            categories: ["Street", "Everyday"],
            tags: ["muted", "daylight"],
            isPublished: true,
            provenance: RecipeProvenanceTransport(sourceRecipeID: nil, sourceAuthorID: nil),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            settings: [RecipeSettingTransport(key: "film_simulation", value: "Classic Chrome")]
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        XCTAssertEqual(try decoder.decode(RecipeTransport.self, from: encoder.encode(recipe)), recipe)
    }

    func testRecipeExampleContextMatchesEverySelectedFacetOnTheSameExample() throws {
        let filter = RecipeExampleContextFilter(
            subjects: ["street"],
            lighting: ["overcast"],
            looks: ["muted"]
        )
        let matching = RecipeExampleContext(
            subjects: ["street", "portrait"],
            lighting: ["overcast"],
            looks: ["muted"]
        )
        let differentLighting = RecipeExampleContext(
            subjects: ["street"],
            lighting: ["golden_hour"],
            looks: ["muted"]
        )

        XCTAssertTrue(filter.matches(matching))
        XCTAssertFalse(filter.matches(differentLighting))
        XCTAssertFalse(filter.matches(nil))
        XCTAssertEqual(try JSONDecoder().decode(
            RecipeExampleContext.self,
            from: JSONEncoder().encode(matching)
        ), matching)
    }

    func testRecipeImageTransportRemainsDecodableWithoutContextMetadata() throws {
        let data = Data(#"{"id":"image-1","url":null,"derivative_urls":{},"processing_status":"ready"}"#.utf8)

        let image = try JSONDecoder().decode(RecipeImageTransport.self, from: data)

        XCTAssertNil(image.exampleContext)
    }

    @MainActor
    func testCommunityRecipeRequestIncludesStructuredExampleContextFilters() async throws {
        let response = RecipePageTransport(
            data: [],
            meta: RecipePageMetadata(currentPage: 1, lastPage: 1, perPage: 20, total: 0),
            links: nil
        )
        let client = StubAPIClient(responses: [response])
        let repository = RecipeRepository(apiClient: client, localStore: try LocalRecipeStore(inMemory: true))
        let filter = CommunityRecipeFilter(
            cameraModelID: "camera-1",
            compatibilityEvidence: "camera_verified",
            exampleContext: RecipeExampleContextFilter(
                subjects: ["street"],
                lighting: ["blue_hour"],
                looks: ["neutral"]
            )
        )

        _ = try await repository.communityRecipes(feed: .popular, filter: filter)

        let query = try XCTUnwrap(client.queryItemRequests.first)
        let values = Dictionary(grouping: query, by: \.name).mapValues { $0.compactMap(\.value) }
        XCTAssertEqual(values["camera_model_id"], ["camera-1"])
        XCTAssertEqual(values["compatibility_evidence"], ["camera_verified"])
        XCTAssertEqual(values["subjects[]"], ["street"])
        XCTAssertEqual(values["lighting[]"], ["blue_hour"])
        XCTAssertEqual(values["looks[]"], ["neutral"])
    }

    func testSavedFilterStorePreservesNamedFilterOrder() {
        let suiteName = "SimRecipesTests.saved-filters-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SavedFilterStore(defaults: defaults)
        let filters = [
            SavedRecipeFilter(
                id: UUID(),
                name: "Muted street",
                filter: CommunityRecipeFilter(
                    search: "street",
                    cameraModelID: "camera-1",
                compatibilityEvidence: "camera_verified",
                    filmSimulation: "Classic Chrome",
                    categorySlugs: ["street"],
                    tags: ["muted"]
                )
            )
        ]

        store.save(filters)

        XCTAssertEqual(store.load(), filters)
    }

    func testRecipePortabilityExportsAndValidatesCameraSettings() throws {
        let camera = SupportedCameraTransport(
            id: "camera-1",
            manufacturer: "Fujifilm",
            name: "X-S20",
            slug: "x-s20",
            capabilities: [
                CameraCapabilityTransport(
                    id: "film",
                    key: "film_simulation",
                    displayName: "Film Simulation",
                    valueType: "enum",
                    allowedValues: .array([.string("Classic Chrome")]),
                    minimum: nil,
                    maximum: nil,
                    step: nil
                )
            ]
        )
        let recipe = RecipeTransport(
            id: "recipe-1",
            name: "Portable recipe",
            description: "A portable look.",
            styleRecommendation: nil,
            cameraModelID: camera.id,
            lens: "23mm",
            categories: ["Street"],
            tags: ["muted"],
            isPublished: false,
            provenance: nil,
            updatedAt: Date(),
            settings: [RecipeSettingTransport(key: "film_simulation", value: "Classic Chrome")]
        )

        let data = try RecipePortabilityService.exportData(recipe: recipe)
        let draft = try RecipePortabilityService.importDraft(from: data, supportedCameras: [camera])

        XCTAssertEqual(draft.name, recipe.name)
        XCTAssertEqual(draft.cameraModelID, camera.id)
        XCTAssertEqual(draft.settings, recipe.settings)
    }

    func testRecipeShareLinkNeverExposesPrivateRecipe() {
        let privateRecipe = makeRecipe(id: "private", isPublished: false)
        let publicRecipe = makeRecipe(id: "public", isPublished: true)

        XCTAssertNil(RecipeShareLink.url(for: privateRecipe))
        XCTAssertEqual(
            RecipeShareLink.url(for: publicRecipe)?.path,
            "/recipes/public"
        )
    }

    func testRecipeCardContentIncludesAccurateSettingsAndPublicLink() {
        var recipe = makeRecipe(id: "card-public")
        recipe = RecipeTransport(
            id: recipe.id,
            name: "A long recipe name for a quiet evening",
            description: recipe.description,
            styleRecommendation: recipe.styleRecommendation,
            cameraModelID: recipe.cameraModelID,
            cameraModelName: "Fujifilm X-S20",
            lens: recipe.lens,
            categories: recipe.categories,
            tags: recipe.tags,
            isPublished: true,
            provenance: recipe.provenance,
            updatedAt: recipe.updatedAt,
            settings: [
                RecipeSettingTransport(key: "film_simulation", value: "Classic Chrome"),
                RecipeSettingTransport(key: "highlight_tone", value: .number(-2)),
                RecipeSettingTransport(key: "grain_effect", value: .object([
                    "roughness": .string("WEAK"), "size": .string("SMALL")
                ]))
            ]
        )

        let content = RecipeShareCardContent.make(from: recipe)

        XCTAssertEqual(content.name, "A long recipe name for a quiet evening")
        XCTAssertEqual(content.cameraName, "Fujifilm X-S20")
        XCTAssertEqual(content.filmSimulation, "Classic Chrome")
        XCTAssertEqual(content.publicURL?.absoluteString, "https://simrecipes.marcel-breuer.dev/recipes/card-public")
        XCTAssertEqual(content.settings.map(\.name), ["Film simulation", "Highlights", "Grain"])
        XCTAssertEqual(content.settings[1].value, "-2")
        XCTAssertEqual(content.settings[2].value, "Roughness: WEAK, Size: SMALL")
    }

    func testPrivateRecipeCardContainsNoPublicOrImageURL() {
        var recipe = makeRecipe(id: "card-private", isPublished: false)
        recipe = RecipeTransport(
            id: recipe.id,
            name: recipe.name,
            description: recipe.description,
            styleRecommendation: recipe.styleRecommendation,
            cameraModelID: recipe.cameraModelID,
            lens: recipe.lens,
            categories: recipe.categories,
            tags: recipe.tags,
            isPublished: false,
            provenance: recipe.provenance,
            updatedAt: recipe.updatedAt,
            settings: recipe.settings,
            images: [RecipeImageTransport(
                id: "private-image",
                url: URL(string: "https://private.example.test/recipes/private-image?signature=secret"),
                derivativeURLs: [:],
                processingStatus: "ready"
            )]
        )

        let content = RecipeShareCardContent.make(from: recipe)

        XCTAssertNil(content.publicURL)
        XCTAssertFalse(content.settings.contains { $0.value.contains("private.example.test") })
    }

    @MainActor
    func testRecipeCardRendererCreatesPNGAndReportsMissingPhoto() throws {
        let content = RecipeShareCardContent.make(from: makeRecipe(id: "card-render"))
        XCTAssertThrowsError(try RecipeShareCardRenderer.renderPNG(
            content: content,
            photo: nil,
            layout: .darkroom,
            crop: .center,
            detail: .summary
        )) { error in
            XCTAssertEqual(error as? RecipeCardError, .missingPhoto)
        }

        let photo = try XCTUnwrap(UIImage(data: makePreviewImageData()))
        let png = try RecipeShareCardRenderer.renderPNG(
            content: content,
            photo: photo,
            layout: .editorial,
            crop: .top,
            detail: .allSettings
        )

        XCTAssertTrue(png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        XCTAssertEqual(RecipeShareCardRenderer.filename(for: "Café / Night"), "cafe-night.png")
        XCTAssertEqual(RecipeShareCardRenderer.filename(for: "///"), "film-recipe.png")
    }

    func testRecipeTransportDecodesAPIResourceShapeAndStructuredSettings() throws {
        let data = #"""
        {
            "id": "recipe-1",
            "name": "Structured Recipe",
            "recommendation": "Street",
            "camera_model": {"id": "camera-1"},
            "categories": [{"id": "category-1", "name": "Street", "slug": "street"}],
            "tags": [{"id": "tag-1", "name": "muted", "slug": "muted"}],
            "status": "private",
            "settings": [
                {"key": "highlight_tone", "value": -2},
                {"key": "grain_effect", "value": {"roughness": "WEAK", "size": "SMALL"}}
            ],
            "images": []
        }
        """#.data(using: .utf8)!

        let recipe = try JSONDecoder().decode(RecipeTransport.self, from: data)

        XCTAssertEqual(recipe.cameraModelID, "camera-1")
        XCTAssertEqual(recipe.categories, ["Street"])
        XCTAssertEqual(recipe.tags, ["muted"])
        XCTAssertEqual(recipe.settings[0].value, .number(-2))
        XCTAssertEqual(
            recipe.settings[1].value,
            .object(["roughness": .string("WEAK"), "size": .string("SMALL")])
        )
    }

    func testRecipePreviewEngineAppliesSupportedSettingsAndReportsUnsupportedSettings() async throws {
        let supported = CameraCapabilityTransport(
            id: "film-simulation",
            key: "film_simulation",
            displayName: "Film Simulation",
            valueType: "enum",
            allowedValues: .array([.string("Classic Chrome")]),
            minimum: nil,
            maximum: nil,
            step: nil
        )
        let result = try await RecipePreviewEngine().render(
            imageData: makePreviewImageData(),
            settings: [
                RecipeSettingTransport(key: "film_simulation", value: .string("Classic Chrome")),
                RecipeSettingTransport(key: "future_setting", value: .number(1))
            ],
            capabilities: [supported]
        )

        XCTAssertFalse(result.imageData.isEmpty)
        XCTAssertEqual(result.simulatedSettingKeys, ["film_simulation"])
        XCTAssertEqual(result.unsupportedSettingKeys, ["future_setting"])
    }

    func testRecipePreviewEngineDistinguishesUnsimulatedApproximationFromCameraSupport() async throws {
        let shift = CameraCapabilityTransport(
            id: "shift", key: "white_balance_shift", displayName: "White Balance Shift", valueType: "object",
            allowedValues: .object(["axes": .array([.string("warm_cool"), .string("green_magenta")])]),
            minimum: -9, maximum: 9, step: 1
        )
        let result = try await RecipePreviewEngine().render(
            imageData: makePreviewImageData(),
            settings: [RecipeSettingTransport(key: "white_balance_shift", value: .object([
                "warm_cool": .number(2), "green_magenta": .number(-4)
            ]))],
            capabilities: [shift]
        )

        XCTAssertEqual(result.unsupportedSettingKeys, [])
        XCTAssertEqual(result.notSimulatedSettingKeys, ["white_balance_shift"])
    }

    @MainActor
    func testRecipePreviewViewModelReportsLoadingAndLoadedStates() async {
        let renderer = BlockingPreviewRenderer()
        let viewModel = RecipePreviewViewModel(renderer: renderer)
        let result = RecipePreviewResult(
            imageData: Data([1, 2, 3]),
            simulatedSettingKeys: ["film_simulation"],
            unsupportedSettingKeys: [],
            notSimulatedSettingKeys: []
        )

        let loadTask = Task {
            await viewModel.load(imageData: Data([1]), settings: [], capabilities: [])
        }
        try? await Task.sleep(nanoseconds: 10_000_000)
        XCTAssertEqual(viewModel.state, .loading)

        await renderer.finish(with: result)
        await loadTask.value

        XCTAssertEqual(viewModel.state, .loaded(result))
    }

    @MainActor
    func testRecipePreviewViewModelReportsRenderingErrors() async {
        let viewModel = RecipePreviewViewModel()

        await viewModel.load(imageData: Data(), settings: [], capabilities: [])

        XCTAssertEqual(
            viewModel.state,
            .failed(RecipePreviewError.invalidImage.localizedDescription)
        )
    }

    func testMultipartBuilderIncludesJSONFieldsAndImageParts() throws {
        var builder = MultipartFormDataBuilder(boundary: "test-boundary")
        builder.append(name: "name", value: "Soft Chrome")
        try builder.appendJSON(name: "tags", value: ["muted", "daylight"])
        builder.appendFile(name: "images[]", filename: "example.jpg", mimeType: "image/jpeg", data: Data([1, 2, 3]))

        let result = builder.finalized()
        let body = String(decoding: result.data, as: UTF8.self)

        XCTAssertEqual(result.contentType, "multipart/form-data; boundary=test-boundary")
        XCTAssertTrue(body.contains("name=\"name\""))
        XCTAssertTrue(body.contains("Soft Chrome"))
        XCTAssertTrue(body.contains("[\"muted\",\"daylight\"]"))
        XCTAssertTrue(body.contains("filename=\"example.jpg\""))
    }

    @MainActor
    func testRecipeDraftStorePersistsImageBackedDrafts() throws {
        let suiteName = "SimRecipesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let store = RecipeDraftStore(defaults: defaults)
        var draft = RecipeDraft()
        draft.name = "Offline draft"
        draft.images = [RecipeDraftImage(filename: "example.jpg", data: Data([1, 2, 3]))]

        try store.save(draft)

        XCTAssertEqual(try store.draft(id: "new"), draft)
    }

    func testProfileTransportCodableRoundTrip() throws {
        let profile = ProfileTransport(
            id: "profile-1",
            username: "marcel",
            displayName: "Marcel",
            biography: "Street photography recipes.",
            cameraModel: CameraModelTransport(id: "camera-1", name: "X-S20", slug: "x-s20"),
            profileImageURL: URL(string: "https://cdn.example.test/profile.jpg"),
            publishedRecipes: [
                PublishedRecipeSummaryTransport(
                    id: "recipe-1",
                    name: "Soft Chrome",
                    description: nil,
                    cameraModel: nil,
                    publishedAt: Date(timeIntervalSince1970: 1_700_000_000)
                )
            ]
        )

        XCTAssertEqual(try JSONDecoder().decode(ProfileTransport.self, from: JSONEncoder().encode(profile)), profile)
    }

    @MainActor
    func testLocalCollectionStorePersistsOfflineMembershipAndSyncState() throws {
        let suiteName = "SimRecipesCollectionsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LocalCollectionStore(defaults: defaults)
        let recipe = CollectionRecipeTransport(id: "recipe-1", name: "Soft Chrome")
        let collection = RecipeCollectionTransport(
            id: "collection-1",
            name: "Street set",
            isPublic: false,
            sortOrder: 0,
            recipes: [recipe],
            syncState: .pendingMembership
        )

        try store.save([collection])

        XCTAssertEqual(try store.collections(), [collection])
        XCTAssertEqual(try store.collections().first?.syncState, .pendingMembership)
        XCTAssertEqual(try store.collections().first?.recipes.first?.id, "recipe-1")
    }

    func testProfileTransportDecodesCommunityCountsAndCollections() throws {
        let data = #"""
        {
            "id": "profile-1",
            "username": "creator",
            "display_name": "Creator",
            "published_recipes": [],
            "collections": [
                {"id": "collection-1", "name": "Street set", "is_public": true, "sort_order": 0, "recipes": []}
            ],
            "followers_count": 4,
            "following_count": 2,
            "is_following": true
        }
        """#.data(using: .utf8)!

        let profile = try JSONDecoder().decode(ProfileTransport.self, from: data)

        XCTAssertEqual(profile.collections.first?.name, "Street set")
        XCTAssertEqual(profile.followersCount, 4)
        XCTAssertEqual(profile.followingCount, 2)
        XCTAssertTrue(profile.isFollowing)
    }

    func testAPIErrorPayloadPreservesValidationMessages() throws {
        let payload = APIErrorPayload(
            message: "The given data was invalid.",
            errors: ["name": ["The name field is required."]]
        )

        XCTAssertEqual(
            try JSONDecoder().decode(APIErrorPayload.self, from: JSONEncoder().encode(payload)),
            payload
        )

        let nestedPayload = #"{"error":{"code":"validation_failed","message":"The given data was invalid.","details":{"images":["The user image storage quota has been exceeded."]}}}"#.data(using: .utf8)!
        let decodedNestedPayload = try JSONDecoder().decode(APIErrorPayload.self, from: nestedPayload)
        XCTAssertEqual(decodedNestedPayload.userMessage, "The user image storage quota has been exceeded.")
    }

    @MainActor
    func testAuthServiceRestoresAndLogsOutKeychainBackedSession() async throws {
        let session = AuthSession(
            token: "token-1",
            expiresAt: Date().addingTimeInterval(3600),
            user: AuthenticatedUser(id: "user-1", name: "Marcel", email: "marcel@example.test")
        )
        let credentialStore = MemoryCredentialStore()
        credentialStore.data = try JSONEncoder().encode(session)
        let apiClient = StubAPIClient(
            responses: [APIResponse(data: LogoutResponse(loggedOut: true))]
        )
        let authService = AuthService(apiClient: apiClient, credentialStore: credentialStore)

        XCTAssertEqual(authService.session, session)

        try await authService.logout()

        XCTAssertNil(authService.session)
        XCTAssertNil(credentialStore.data)
        XCTAssertEqual(apiClient.requests, ["auth/logout"])
    }

    @MainActor
    func testRepositoryUsesLocalRecipeWithoutCallingAPI() async throws {
        let recipe = makeRecipe(id: "cached")
        let apiClient = StubAPIClient()
        let localStore = try LocalRecipeStore(inMemory: true)
        try localStore.upsert(recipe)
        let repository = RecipeRepository(apiClient: apiClient, localStore: localStore)

        let result = try await repository.recipe(id: recipe.id)

        XCTAssertEqual(result, recipe)
        XCTAssertTrue(apiClient.requests.isEmpty)
    }

    @MainActor
    func testRepositoryRequestsSimilarRecipesFromVersionedEndpoint() async throws {
        let similar = makeRecipe(id: "similar")
        let apiClient = StubAPIClient(responses: [APIResponse(data: [similar])])
        let repository = RecipeRepository(
            apiClient: apiClient,
            localStore: try LocalRecipeStore(inMemory: true)
        )

        let result = try await repository.similarRecipes(id: "source")

        XCTAssertEqual(result, [similar])
        XCTAssertEqual(apiClient.requests, ["recipes/source/similar"])
    }

    @MainActor
    func testRepositoryRefreshesRemoteRecipeAndPersistsIt() async throws {
        let recipe = makeRecipe(id: "remote")
        let apiClient = StubAPIClient(responses: [recipe])
        let localStore = try LocalRecipeStore(inMemory: true)
        let repository = RecipeRepository(apiClient: apiClient, localStore: localStore)

        let result = try await repository.recipe(id: recipe.id)

        XCTAssertEqual(result, recipe)
        XCTAssertEqual(try localStore.recipe(id: recipe.id), recipe)
        XCTAssertEqual(apiClient.requests, ["recipes/remote"])
        XCTAssertEqual(try localStore.syncState(for: recipe.id), .synced)
    }

    @MainActor
    func testRepositoryReportsConflictForPendingPrivateRecipe() async throws {
        let localRecipe = makeRecipe(id: "conflict", isPublished: false)
        let remoteRecipe = makeRecipe(id: "conflict", name: "Remote update", isPublished: false)
        let apiClient = StubAPIClient(responses: [remoteRecipe])
        let localStore = try LocalRecipeStore(inMemory: true)
        try localStore.saveLocally(localRecipe)
        let repository = RecipeRepository(apiClient: apiClient, localStore: localStore)

        do {
            _ = try await repository.refreshRecipe(id: localRecipe.id)
            XCTFail("Expected a sync conflict")
        } catch let error as RecipeSyncError {
            XCTAssertEqual(error, .conflict(recipeID: localRecipe.id))
        }

        XCTAssertEqual(try localStore.syncState(for: localRecipe.id), .conflict)
    }

    @MainActor
    func testLocalStoreOffersExplicitServerConflictResolution() throws {
        let localRecipe = makeRecipe(id: "resolution", name: "Keep local", isPublished: false)
        let serverRecipe = makeRecipe(id: "resolution", name: "Keep server", isPublished: false)
        let localStore = try LocalRecipeStore(inMemory: true)

        try localStore.saveLocally(localRecipe)
        XCTAssertEqual(try localStore.mergeRemote(serverRecipe), .conflict)
        XCTAssertEqual(try localStore.conflictServerRecipe(for: localRecipe.id)?.name, "Keep server")

        try localStore.resolveConflict(id: localRecipe.id, resolution: .keepServer)

        XCTAssertEqual(try localStore.recipe(id: localRecipe.id)?.name, "Keep server")
        XCTAssertEqual(try localStore.syncState(for: localRecipe.id), .synced)
    }

    @MainActor
    func testRepositorySynchronizesPaginatedRecipes() async throws {
        let firstRecipe = makeRecipe(id: "page-1")
        let secondRecipe = makeRecipe(id: "page-2")
        let page = RecipePageTransport(
            data: [firstRecipe, secondRecipe],
            meta: RecipePageMetadata(currentPage: 2, lastPage: 3, perPage: 2, total: 6),
            links: RecipePageLinks(next: URL(string: "https://api.example.test/api/v1/recipes?page=3"))
        )
        let apiClient = StubAPIClient(responses: [page])
        let localStore = try LocalRecipeStore(inMemory: true)
        let repository = RecipeRepository(apiClient: apiClient, localStore: localStore)

        let result = try await repository.refreshRecipes(page: 2)

        XCTAssertEqual(result.recipes, [firstRecipe, secondRecipe])
        XCTAssertEqual(result.currentPage, 2)
        XCTAssertEqual(result.lastPage, 3)
        XCTAssertTrue(result.conflicts.isEmpty)
        XCTAssertEqual(
            try localStore.recipes().map(\.id).sorted(),
            [firstRecipe.id, secondRecipe.id].sorted()
        )
        XCTAssertEqual(apiClient.requests, ["recipes"])
    }

    @MainActor
    func testPublishedRecipesCannotBeEditedLocally() throws {
        let localStore = try LocalRecipeStore(inMemory: true)
        try localStore.upsert(makeRecipe(id: "published"))

        XCTAssertThrowsError(try localStore.saveLocally(makeRecipe(id: "published", name: "Changed"))) { error in
            XCTAssertEqual(error as? RecipeStoreError, .publishedRecipeIsImmutable)
        }
    }

    private func makeRecipe(
        id: String,
        name: String = "Soft Chrome",
        isPublished: Bool = true
    ) -> RecipeTransport {
        RecipeTransport(
            id: id,
            name: name,
            description: "A muted everyday recipe.",
            styleRecommendation: nil,
            cameraModelID: "fujifilm-x-s20",
            lens: nil,
            categories: ["Everyday"],
            tags: ["muted"],
            isPublished: isPublished,
            provenance: nil,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            settings: [RecipeSettingTransport(key: "film_simulation", value: "Classic Chrome")]
        )
    }

    private func makePreviewImageData() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).jpegData(withCompressionQuality: 0.9) { rendererContext in
            UIColor.systemBlue.setFill()
            rendererContext.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
    }

    func testOnlyUSBPTPCameraWithX20ModelNameIsCandidate() {
        let camera = CameraDescriptor(
            id: "camera-1",
            name: "FUJIFILM X-S20",
            productKind: "Camera",
            serialNumber: "serial-1",
            transportType: "USB",
            usbVendorID: 1,
            usbProductID: 2,
            supportsPTP: true
        )

        XCTAssertTrue(camera.isX20Candidate)
    }

    func testNameAloneDoesNotQualifyCameraCandidate() {
        let camera = CameraDescriptor(
            id: "camera-1",
            name: "X-S20",
            productKind: "Camera",
            serialNumber: nil,
            transportType: "USB",
            usbVendorID: 0,
            usbProductID: 0,
            supportsPTP: true
        )

        XCTAssertFalse(camera.isX20Candidate)
    }

    func testCameraCompatibilityPreflightAcceptsSupportedRecipeValues() {
        let camera = SupportedCameraTransport(
            id: "fujifilm-x-s20",
            manufacturer: "Fujifilm",
            name: "Fujifilm X-S20",
            slug: "x-s20",
            capabilities: [
                CameraCapabilityTransport(
                    id: "film",
                    key: "film_simulation",
                    displayName: "Film Simulation",
                    valueType: "enum",
                    allowedValues: .array([.string("Classic Chrome")]),
                    minimum: nil,
                    maximum: nil,
                    step: nil
                ),
                CameraCapabilityTransport(
                    id: "iso",
                    key: "iso",
                    displayName: "ISO",
                    valueType: "integer",
                    allowedValues: nil,
                    minimum: 64,
                    maximum: 51200,
                    step: 1
                )
            ]
        )
        let recipe = RecipeTransport(
            id: "compatible",
            name: "Compatible",
            description: nil,
            styleRecommendation: nil,
            cameraModelID: camera.id,
            lens: nil,
            categories: [],
            tags: [],
            isPublished: false,
            provenance: nil,
            updatedAt: Date(),
            settings: [
                RecipeSettingTransport(key: "film_simulation", value: "Classic Chrome"),
                RecipeSettingTransport(key: "iso", value: .number(400))
            ]
        )

        let result = CameraCompatibilityEvaluator.evaluate(recipe: recipe, camera: camera)

        XCTAssertTrue(result.isTransferSafe)
        XCTAssertTrue(result.issues.isEmpty)
        XCTAssertEqual(result.evidenceLevel, .unknown)
    }

    func testCameraCompatibilityEvidenceUsesTheLeastVerifiedRecipeSetting() {
        let camera = SupportedCameraTransport(
            id: "camera-1",
            manufacturer: "Fujifilm",
            name: "X-S20",
            slug: "x-s20",
            capabilities: [
                CameraCapabilityTransport(
                    id: "film",
                    key: "film_simulation",
                    displayName: "Film Simulation",
                    valueType: "enum",
                    allowedValues: .array([.string("Classic Chrome")]),
                    minimum: nil,
                    maximum: nil,
                    step: nil,
                    evidence: CameraCapabilityEvidenceTransport(
                        level: "camera_verified",
                        source: "Hardware validation record",
                        firmware: "1.31",
                        verifiedAt: "2026-10-29T10:00:00Z"
                    )
                ),
                CameraCapabilityTransport(
                    id: "grain",
                    key: "grain_effect",
                    displayName: "Grain Effect",
                    valueType: "enum",
                    allowedValues: .array([.string("WEAK")]),
                    minimum: nil,
                    maximum: nil,
                    step: nil,
                    evidence: CameraCapabilityEvidenceTransport(
                        level: "catalog_only",
                        source: nil,
                        firmware: nil,
                        verifiedAt: nil
                    )
                )
            ]
        )
        let recipe = makeRecipe(id: "evidence", isPublished: false)
        let recipeWithSettings = RecipeTransport(
            id: recipe.id,
            name: recipe.name,
            description: recipe.description,
            styleRecommendation: recipe.styleRecommendation,
            cameraModelID: camera.id,
            lens: recipe.lens,
            categories: recipe.categories,
            tags: recipe.tags,
            isPublished: recipe.isPublished,
            provenance: recipe.provenance,
            updatedAt: recipe.updatedAt,
            settings: [
                RecipeSettingTransport(key: "film_simulation", value: "Classic Chrome"),
                RecipeSettingTransport(key: "grain_effect", value: "WEAK")
            ]
        )

        let result = CameraCompatibilityEvaluator.evaluate(recipe: recipeWithSettings, camera: camera)

        XCTAssertEqual(result.evidenceLevel, .catalogOnly)
        XCTAssertEqual(result.settingEvidence.map(\.status), [.catalogueMatch, .catalogueMatch])
    }

    func testCameraCompatibilityPreflightExplainsUnsupportedAndOutOfRangeValues() {
        let camera = SupportedCameraTransport(
            id: "fujifilm-x-s20",
            manufacturer: "Fujifilm",
            name: "Fujifilm X-S20",
            slug: "x-s20",
            capabilities: [
                CameraCapabilityTransport(
                    id: "film",
                    key: "film_simulation",
                    displayName: "Film Simulation",
                    valueType: "enum",
                    allowedValues: .array([.string("Classic Chrome")]),
                    minimum: nil,
                    maximum: nil,
                    step: nil
                ),
                CameraCapabilityTransport(
                    id: "iso",
                    key: "iso",
                    displayName: "ISO",
                    valueType: "integer",
                    allowedValues: nil,
                    minimum: 64,
                    maximum: 51200,
                    step: 1
                )
            ]
        )
        let recipe = RecipeTransport(
            id: "incompatible",
            name: "Incompatible",
            description: nil,
            styleRecommendation: nil,
            cameraModelID: camera.id,
            lens: nil,
            categories: [],
            tags: [],
            isPublished: false,
            provenance: nil,
            updatedAt: Date(),
            settings: [
                RecipeSettingTransport(key: "film_simulation", value: "Velvia"),
                RecipeSettingTransport(key: "iso", value: .number(64000)),
                RecipeSettingTransport(key: "clarity", value: .number(0))
            ]
        )

        let result = CameraCompatibilityEvaluator.evaluate(recipe: recipe, camera: camera)

        XCTAssertFalse(result.isTransferSafe)
        XCTAssertEqual(result.issues.map(\.kind), [.unsupportedValue, .outOfRange, .missingCapability])
        XCTAssertEqual(result.evidenceLevel, .unknown)
        XCTAssertEqual(result.settingEvidence.map(\.status), [.unsupported, .unsupported, .unknown])
    }

    func testCameraSessionStateIdentifiesConnectionLifecycle() {
        XCTAssertEqual(CameraSessionState.disconnected, .disconnected)
        XCTAssertEqual(
            CameraSessionState.opening(cameraID: "camera-1"),
            .opening(cameraID: "camera-1")
        )
        XCTAssertEqual(
            CameraSessionState.connected(cameraID: "camera-1"),
            .connected(cameraID: "camera-1")
        )
        XCTAssertNotEqual(
            CameraSessionState.opening(cameraID: "camera-1"),
            .connected(cameraID: "camera-1")
        )
    }

    func testSlotDescriptorsExposeOnlyTheSelectedSlotAsReadable() {
        let descriptors = CameraSlotDescriptorFactory.make(
            slots: CameraSlot.allCases,
            currentSnapshot: CameraSlotSnapshot(slot: .c2, properties: [0xD192: Data([1, 0])])
        )

        XCTAssertEqual(descriptors.count, 4)
        XCTAssertEqual(descriptors[1].slot, .c2)
        XCTAssertEqual(descriptors[1].name, nil)
        XCTAssertEqual(descriptors[1].readState, .readable(propertyCount: 1))
        XCTAssertEqual(descriptors[0].readState, .notSelected)
    }

    func testGetDeviceInfoCommandIsReadOnlyPTPCommand() {
        XCTAssertEqual(
            Array(PTPCommand.getDeviceInfo(transactionID: 1).encoded),
            [12, 0, 0, 0, 1, 0, 1, 16, 1, 0, 0, 0]
        )
    }

    func testGetDevicePropertyValueCommandUsesPropertyParameter() {
        XCTAssertEqual(
            Array(PTPCommand.getDevicePropValue(propertyCode: 0xD18C, transactionID: 1).encoded),
            [16, 0, 0, 0, 1, 0, 21, 16, 1, 0, 0, 0, 140, 209, 0, 0]
        )
    }

    func testSetDevicePropertyValueCommandAndDataContainerEncodeSeparately() {
        let command = PTPCommand.setDevicePropValue(propertyCode: 0xD192, transactionID: 7)
        let data = PTPDataContainer(code: command.code, transactionID: 7, payload: Data([2, 0])).encoded

        XCTAssertEqual(
            Array(command.encoded),
            [16, 0, 0, 0, 1, 0, 22, 16, 7, 0, 0, 0, 146, 209, 0, 0]
        )
        XCTAssertEqual(
            Array(data),
            [14, 0, 0, 0, 2, 0, 22, 16, 7, 0, 0, 0, 2, 0]
        )
    }

    func testWriteValidatorRequiresMatchingConfirmationAndSupportedProperties() {
        let properties = [UInt16(0xD192): Data([1, 0])]
        let supportedProperties: Set<UInt16> = [0xD192]

        XCTAssertEqual(
            CameraSlotWriteValidator.validationError(
                slot: .c1,
                properties: properties,
                supportedPropertyCodes: supportedProperties,
                confirmation: CameraSlotOverwriteConfirmation(slot: .c2)
            )?.errorDescription,
            CameraServiceError.confirmationDoesNotMatchSlot.errorDescription
        )

        XCTAssertNil(
            CameraSlotWriteValidator.validationError(
                slot: .c1,
                properties: properties,
                supportedPropertyCodes: supportedProperties,
                confirmation: CameraSlotOverwriteConfirmation(slot: .c1)
            )
        )

        XCTAssertEqual(
            CameraSlotWriteValidator.validationError(
                slot: .c1,
                properties: properties,
                supportedPropertyCodes: [],
                confirmation: CameraSlotOverwriteConfirmation(slot: .c1)
            )?.errorDescription,
            CameraServiceError.unsupportedProperty(0xD192).errorDescription
        )
    }

    func testWriteRegistryBlocksUnvalidatedModelFirmwareSlotAndSetting() {
        let registry = CameraRecipeWriteRegistry(profiles: [
            CameraValidatedWriteProfile(
                modelID: "test-camera", firmwareVersion: "1.0",
                slots: [.c1: ["film_simulation": CameraValidatedPropertyEncoding(propertyCode: 0x9000, encodingID: "test-only")]]
            )
        ])

        XCTAssertEqual(registry.profiles.count, 1)
        XCTAssertTrue(CameraRecipeWriteRegistry.production.profiles.isEmpty)
        XCTAssertEqual(registry.availability(modelID: "other-camera", firmwareVersion: "1.0", slot: .c1, settingKeys: ["film_simulation"]).blockingReason, "Camera model other-camera has no validated write profile.")
        XCTAssertEqual(registry.availability(modelID: "test-camera", firmwareVersion: "2.0", slot: .c1, settingKeys: ["film_simulation"]).blockingReason, "Firmware 2.0 is not validated for camera model test-camera.")
        XCTAssertEqual(registry.availability(modelID: "test-camera", firmwareVersion: "1.0", slot: .c2, settingKeys: ["film_simulation"]).blockingReason, "Slot C2 is not validated for writes.")
        XCTAssertEqual(registry.availability(modelID: "test-camera", firmwareVersion: "1.0", slot: .c1, settingKeys: ["grain_effect"]).blockingReason, "Write encodings are not validated for: grain_effect.")
        XCTAssertEqual(registry.availability(modelID: "test-camera", firmwareVersion: "1.0", slot: .c1, settingKeys: ["film_simulation"]), .enabled)
    }

    @MainActor
    func testCameraServiceAcceptsInjectedWriteProfileForPreflightOnly() {
        let registry = CameraRecipeWriteRegistry(profiles: [
            CameraValidatedWriteProfile(
                modelID: "test-camera", firmwareVersion: "1.0",
                slots: [.c1: ["film_simulation": CameraValidatedPropertyEncoding(propertyCode: 0x9000, encodingID: "test-only")]]
            )
        ])
        let service = ImageCaptureCameraService(writeRegistry: registry, cameraModelID: "test-camera", firmwareVersion: "1.0")
        XCTAssertEqual(service.recipeWriteAvailability, .enabled)
        let unsupportedSlot = service.writePreflight(slot: .c2, occupancy: .unknown, settingKeys: ["film_simulation"])
        XCTAssertEqual(unsupportedSlot.availability.blockingReason, "Slot C2 is not validated for writes.")
        let partial = service.writePreflight(slot: .c1, occupancy: .unknown, settingKeys: ["film_simulation", "grain_effect"])
        XCTAssertEqual(partial.availability.blockingReason, "Write encodings are not validated for: grain_effect.")
        XCTAssertEqual(partial.settingsToWrite, ["film_simulation"])
        XCTAssertEqual(partial.skippedSettings, ["grain_effect"])
    }

    @MainActor
    func testWriteCoordinatorCapturesBackupBeforeWriting() async throws {
        let backend = FakeCameraPropertyBackend(values: [0x9000: Data([1])])
        let result = try await CameraRecipeWriteCoordinator.write(
            slot: .c1, values: [0x9000: Data([2])], confirmation: CameraSlotOverwriteConfirmation(slot: .c1), backend: backend
        )

        XCTAssertEqual(backend.events, ["read:36864", "write:36864", "read:36864"])
        XCTAssertEqual(result.status, .verified)
    }

    @MainActor
    func testWriteCoordinatorReportsBackupFailureWithoutWriting() async throws {
        let backend = FakeCameraPropertyBackend(values: [0x9000: Data([1])])
        backend.failBackupFor = 0x9000
        let result = try await CameraRecipeWriteCoordinator.write(
            slot: .c1, values: [0x9000: Data([2])], confirmation: CameraSlotOverwriteConfirmation(slot: .c1), backend: backend
        )
        XCTAssertEqual(result.status, .failed)
        XCTAssertTrue(result.message?.contains("cannot be restored") == true)
        XCTAssertEqual(result.properties.map(\.status), [.failed])
        XCTAssertFalse(backend.events.contains(where: { $0.hasPrefix("write:") }))
    }

    @MainActor
    func testWriteCoordinatorRejectsMismatchedConfirmation() async {
        let backend = FakeCameraPropertyBackend(values: [0x9000: Data([1])])
        do {
            _ = try await CameraRecipeWriteCoordinator.write(
                slot: .c1, values: [0x9000: Data([2])], confirmation: CameraSlotOverwriteConfirmation(slot: .c2), backend: backend
            )
            XCTFail("Mismatched confirmation must be rejected.")
        } catch let error as CameraServiceError {
            XCTAssertEqual(error.localizedDescription, CameraServiceError.confirmationDoesNotMatchSlot.localizedDescription)
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertTrue(backend.events.isEmpty)
    }

    @MainActor
    func testWriteCoordinatorReportsReadbackMismatchAsFailedAfterRestore() async throws {
        let backend = FakeCameraPropertyBackend(values: [0x9000: Data([1])])
        backend.mismatchReadbackOnceFor = 0x9000
        let result = try await CameraRecipeWriteCoordinator.write(
            slot: .c1, values: [0x9000: Data([2])], confirmation: CameraSlotOverwriteConfirmation(slot: .c1), backend: backend
        )
        XCTAssertEqual(result.status, .failed)
        XCTAssertEqual(backend.values[0x9000], Data([1]))
    }

    @MainActor
    func testWriteCoordinatorReportsDisconnectMidWriteAsUnknown() async throws {
        let backend = FakeCameraPropertyBackend(values: [0x9000: Data([1])])
        backend.disconnectAfterWrite = true
        let result = try await CameraRecipeWriteCoordinator.write(
            slot: .c1, values: [0x9000: Data([2])], confirmation: CameraSlotOverwriteConfirmation(slot: .c1), backend: backend
        )
        XCTAssertEqual(result.status, .unknown)
        XCTAssertNotNil(result.properties.first(where: { $0.propertyCode == 0x9000 }))
    }

    @MainActor
    func testWriteCoordinatorVerifiesOnlyAfterMatchingReadback() async throws {
        let backend = FakeCameraPropertyBackend(values: [0x9000: Data([1])])
        let result = try await CameraRecipeWriteCoordinator.write(
            slot: .c1, values: [0x9000: Data([2])], confirmation: CameraSlotOverwriteConfirmation(slot: .c1), backend: backend
        )
        XCTAssertEqual(result.status, .verified)
        XCTAssertEqual(result.properties.map(\.status), [.verified])
    }

    @MainActor
    func testCameraTransferLoadsServiceSlotsAndRequiresOverwriteConfirmation() async throws {
        let camera = CameraDescriptor(
            id: "camera-1",
            name: "FUJIFILM X-S20",
            productKind: "Camera",
            serialNumber: nil,
            transportType: "USB",
            usbVendorID: 1,
            usbProductID: 2,
            supportsPTP: true
        )
        let service = StubCameraService(discoveredCameras: [camera])
        service.currentSnapshot = CameraSlotSnapshot(slot: .c2, properties: [0xD192: Data([1])])
        let viewModel = CameraTransferViewModel(recipe: makeRecipe(id: "transfer"), cameraService: service)

        await viewModel.start()
        await viewModel.connect(to: camera)

        XCTAssertEqual(viewModel.slots.map(\.slot), CameraSlot.allCases)
        XCTAssertEqual(viewModel.selectedSlot, .c2)
        XCTAssertEqual(viewModel.slots.first(where: { $0.slot == .c2 })?.propertyCount, 1)

        viewModel.requestTransfer()

        XCTAssertTrue(viewModel.showingOverwriteConfirmation)
        XCTAssertEqual(viewModel.phase, .ready)
    }

    @MainActor
    func testCameraTransferIsBlockedWhenHardwareEvidenceIsIncomplete() async throws {
        let camera = CameraDescriptor(
            id: "camera-1",
            name: "FUJIFILM X-S20",
            productKind: "Camera",
            serialNumber: nil,
            transportType: "USB",
            usbVendorID: 1,
            usbProductID: 2,
            supportsPTP: true
        )
        let service = StubCameraService(discoveredCameras: [camera])
        service.recipeWriteAvailability = .blocked(reason: "Hardware validation is incomplete.")
        service.currentSnapshot = CameraSlotSnapshot(slot: .c2, properties: [:])
        let viewModel = CameraTransferViewModel(recipe: makeRecipe(id: "blocked-transfer"), cameraService: service)

        await viewModel.start()
        await viewModel.connect(to: camera)

        XCTAssertFalse(viewModel.canTransfer)
        XCTAssertEqual(viewModel.recipeWriteBlockingReason, "Hardware validation is incomplete.")
        XCTAssertEqual(viewModel.slots.first(where: { $0.slot == .c1 })?.detail, "Not selected · contents unknown")

        viewModel.requestTransfer()
        await viewModel.confirmTransfer()

        XCTAssertFalse(viewModel.showingOverwriteConfirmation)
        XCTAssertNil(service.transferredRecipeID)
        XCTAssertEqual(viewModel.phase, .ready)
        XCTAssertNil(viewModel.resultMessage)
    }

    @MainActor
    func testImageCaptureAdapterRejectsUnvalidatedRecipeWrites() async {
        let service = ImageCaptureCameraService()
        let plan = service.writePreflight(slot: .c1, occupancy: .unknown, settingKeys: ["film_simulation"])
        XCTAssertEqual(plan.slot, .c1)
        XCTAssertEqual(plan.occupancy, .unknown)
        XCTAssertTrue(plan.settingsToWrite.isEmpty)
        XCTAssertEqual(plan.skippedSettings, ["film_simulation"])
        XCTAssertNotNil(plan.availability.blockingReason)
        if case .cannotRestore = plan.backup {} else { XCTFail("Unvalidated backup behavior must be explicit.") }

        do {
            let result = try await service.writeRecipe(
                to: .c1,
                properties: [0xD192: Data([1])],
                settingKeys: ["film_simulation"],
                supportedPropertyCodes: [0xD192],
                confirmation: CameraSlotOverwriteConfirmation(slot: .c1)
            )
            XCTAssertEqual(result.status, .failed)
            XCTAssertTrue(result.message?.contains("cannot safely encode") == true)
        } catch let error as CameraServiceError {
            XCTAssertEqual(
                error.localizedDescription,
                CameraServiceError.recipeTransferEncodingUnavailable.localizedDescription
            )
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    func testCameraTransferNeverReportsSuccessWhenAdapterFails() async throws {
        let camera = CameraDescriptor(
            id: "camera-1",
            name: "FUJIFILM X-S20",
            productKind: "Camera",
            serialNumber: nil,
            transportType: "USB",
            usbVendorID: 1,
            usbProductID: 2,
            supportsPTP: true
        )
        let service = StubCameraService(discoveredCameras: [camera])
        service.transferError = CameraServiceError.recipeTransferEncodingUnavailable
        let viewModel = CameraTransferViewModel(recipe: makeRecipe(id: "transfer"), cameraService: service)

        await viewModel.start()
        await viewModel.connect(to: camera)
        await viewModel.confirmTransfer()

        XCTAssertEqual(viewModel.phase, .failed(CameraServiceError.recipeTransferEncodingUnavailable.localizedDescription))
        XCTAssertNil(viewModel.resultMessage)
        XCTAssertEqual(viewModel.errorMessage, CameraServiceError.recipeTransferEncodingUnavailable.localizedDescription)
    }

    func testPTPResponseHeaderRejectsMalformedResponses() {
        XCTAssertNil(PTPResponseHeader(data: Data(repeating: 0, count: 11)))
        XCTAssertNil(PTPResponseHeader(data: Data(repeating: 0, count: 12)))
    }

    func testPTPResponseHeaderParsesSuccessfulResponse() {
        let response = Data([12, 0, 0, 0, 3, 0, 1, 32, 1, 0, 0, 0])

        XCTAssertEqual(
            PTPResponseHeader(data: response),
            PTPResponseHeader(
                length: 12,
                type: 3,
                responseCode: PTPResponseHeader.successResponseCode,
                transactionID: 1
            )
        )
    }

    func testRecipeScanParserMapsLocalizedAndVariantLabelsToCameraCapabilities() {
        let capabilities = scanTestCapabilities()
        let fields = RecipeScanParser.parse([
            RecipeScanOCRLine(text: "Film Simulation: Classic Chrome", confidence: 0.98),
            RecipeScanOCRLine(text: "Körnungseffekt: Weak", confidence: 0.91),
            RecipeScanOCRLine(text: "Lichter: −1", confidence: 0.88)
        ], capabilities: capabilities)

        XCTAssertEqual(fields.compactMap(\.capabilityKey), ["film_simulation", "grain_effect", "highlight_tone"])
        XCTAssertEqual(fields[0].settingValue, .string("Classic Chrome"))
        XCTAssertEqual(fields[1].settingValue, .string("Weak"))
        XCTAssertEqual(fields[2].settingValue, .number(-1))
        XCTAssertTrue(fields.allSatisfy(\.isSelected))
        XCTAssertEqual(fields.first?.sourceText, "Film Simulation: Classic Chrome")
    }

    func testCaptureMetadataParserReadsExifAndOnlySelectsSupportedFujifilmValues() {
        let capabilities = [
            CameraCapabilityTransport(
                id: "film", key: "film_simulation", displayName: "Film Simulation", valueType: "enum",
                allowedValues: .array([.string("Classic Chrome"), .string("PROVIA/STANDARD")]), minimum: nil, maximum: nil, step: nil
            ),
            CameraCapabilityTransport(
                id: "dynamic-range", key: "dynamic_range", displayName: "Dynamic Range", valueType: "enum",
                allowedValues: .array([.string("DR100"), .string("DR200")]), minimum: nil, maximum: nil, step: nil
            ),
            CameraCapabilityTransport(
                id: "chrome", key: "color_chrome_effect", displayName: "Color Chrome Effect", valueType: "enum",
                allowedValues: .array([.string("OFF"), .string("WEAK"), .string("STRONG")]), minimum: nil, maximum: nil, step: nil
            ),
            CameraCapabilityTransport(
                id: "highlight", key: "highlight_tone", displayName: "Highlight Tone", valueType: "integer",
                allowedValues: nil, minimum: -4, maximum: 4, step: 1
            )
        ]
        let properties: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: ["Make": "FUJIFILM", "Model": "X-S20"],
            kCGImagePropertyExifDictionary: [
                "LensModel": "XF 35mm F1.4 R",
                "ISOSpeedRatings": [400],
                "ExposureTime": 0.01,
                "FNumber": 2.8,
                "FocalLength": 35.0
            ],
            kCGImagePropertyMakerFujiDictionary: [
                "FilmMode": 0x0600,
                "DynamicRangeSetting": 0x0200,
                "ColorChromeEffect": 32,
                "HighlightTone": -16
            ],
            kCGImagePropertyGPSDictionary: [
                "Latitude": 37.33,
                "LatitudeRef": "N",
                "Longitude": 122.03,
                "LongitudeRef": "W"
            ]
        ]

        let result = RecipeCaptureMetadataParser.parse(properties: properties, capabilities: capabilities)

        XCTAssertTrue(result.isFujifilmJPEG)
        XCTAssertEqual(result.metadata.source, "fujifilm_jpeg")
        XCTAssertEqual(result.metadata.cameraModel, "X-S20")
        XCTAssertEqual(result.metadata.lensModel, "XF 35mm F1.4 R")
        XCTAssertEqual(result.metadata.exposure?.iso, 400)
        XCTAssertEqual(result.metadata.location, RecipeCaptureLocation(latitude: 37.33, longitude: -122.03))
        XCTAssertEqual(Set(result.metadata.settings.map(\.settingKey)), Set(["film_simulation", "color_chrome_effect", "highlight_tone"]))
        XCTAssertEqual(result.metadata.settings.first?.value, .string("Classic Chrome"))
        XCTAssertEqual(result.metadata.settings.first(where: { $0.settingKey == "color_chrome_effect" })?.value, .string("WEAK"))
        XCTAssertEqual(result.metadata.settings.first(where: { $0.settingKey == "highlight_tone" })?.value, .number(1))
        XCTAssertEqual(result.fields.first(where: { $0.capabilityKey == "dynamic_range" })?.status, .unsupportedValue)
        XCTAssertFalse(result.fields.first(where: { $0.capabilityKey == "dynamic_range" })?.isSelected ?? true)
    }

    func testCaptureMetadataImagePreparationKeepsMetadataSeparateAndStripsGpsFromJpeg() throws {
        let metadata = RecipeCaptureMetadata(
            cameraMake: "FUJIFILM",
            cameraModel: "X-S20",
            location: RecipeCaptureLocation(latitude: 37.33, longitude: -122.03)
        )
        let prepared = try RecipeImagePreparer.prepare(
            makeDarkroomJPEG(includeGPS: true),
            filename: "capture.jpg",
            captureMetadata: metadata
        )
        let source = try XCTUnwrap(CGImageSourceCreateWithData(prepared.data as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]

        XCTAssertEqual(prepared.captureMetadata, metadata)
        XCTAssertNil(properties?[kCGImagePropertyGPSDictionary])
    }

    func testOldRecipeDraftImageWithoutCaptureMetadataStillDecodes() throws {
        let data = Data(#"{"id":"11111111-1111-4111-8111-111111111111","filename":"old.jpg","mimeType":"image/jpeg","data":"AQID"}"#.utf8)

        let image = try JSONDecoder().decode(RecipeDraftImage.self, from: data)

        XCTAssertEqual(image.data, Data([1, 2, 3]))
        XCTAssertNil(image.captureMetadata)
    }

    func testRecipeScanParserUsesStableDecimalParsingAcrossLocales() {
        let capability = CameraCapabilityTransport(
            id: "compensation", key: "exposure_compensation", displayName: "Exposure Compensation",
            valueType: "decimal", allowedValues: nil, minimum: -2, maximum: 2, step: 0.1
        )

        let field = RecipeScanParser.resolve(
            label: "Belichtungskorrektur", rawValue: "−1,5 EV", confidence: 0.95,
            capabilities: [capability]
        )

        XCTAssertEqual(field.capabilityKey, "exposure_compensation")
        XCTAssertEqual(field.settingValue, .number(-1.5))
        XCTAssertEqual(field.status, .ready)
    }

    func testRecipeScanParserFlagsUnknownUnsupportedAndDuplicateOCRFields() {
        let capabilities = scanTestCapabilities()
        let fields = RecipeScanParser.parse([
            RecipeScanOCRLine(text: "Film Simulation: Velvia", confidence: 0.96),
            RecipeScanOCRLine(text: "Mystery Setting: Auto", confidence: 0.93),
            RecipeScanOCRLine(text: "Lichter: -1", confidence: 0.96),
            RecipeScanOCRLine(text: "Highlight Tone: +2", confidence: 0.96)
        ], capabilities: capabilities)

        XCTAssertEqual(fields[0].status, .unsupportedValue)
        XCTAssertNil(fields[0].settingValue)
        XCTAssertEqual(fields[1].status, .unknownLabel)
        XCTAssertEqual(fields[2].status, .duplicate)
        XCTAssertEqual(fields[3].status, .duplicate)
        XCTAssertTrue(fields.allSatisfy { !$0.isSelected })
    }

    func testRecipeScanParserFlagsLowConfidenceForExplicitReview() {
        let field = RecipeScanParser.resolve(
            label: "Grain", rawValue: "Weak", confidence: 0.4,
            capabilities: scanTestCapabilities()
        )

        XCTAssertEqual(field.status, .lowConfidence)
        XCTAssertFalse(field.isSelected)
        XCTAssertEqual(field.settingValue, .string("Weak"))
    }

    func testRecipeScanParserFlagsAmbiguousCapabilityLabelsWithoutGuessing() {
        let capabilities = [
            CameraCapabilityTransport(
                id: "chrome", key: "color_chrome_effect", displayName: "Color Chrome Effect",
                valueType: "enum", allowedValues: .array([.string("Off"), .string("Strong")]),
                minimum: nil, maximum: nil, step: nil
            ),
            CameraCapabilityTransport(
                id: "chrome-blue", key: "color_chrome_fx_blue", displayName: "Color Chrome Effect",
                valueType: "enum", allowedValues: .array([.string("Off"), .string("Strong")]),
                minimum: nil, maximum: nil, step: nil
            )
        ]

        let field = RecipeScanParser.resolve(label: "Color Chrome Effect", rawValue: "Strong", capabilities: capabilities)

        XCTAssertEqual(field.status, .ambiguous)
        XCTAssertNil(field.settingValue)
        XCTAssertFalse(field.isSelected)
    }

    func testRecipeScanParserBuildsObjectCapabilitiesOnlyWhenEveryAxisIsExplicit() {
        let grain = CameraCapabilityTransport(
            id: "grain", key: "grain_effect", displayName: "Grain Effect", valueType: "object",
            allowedValues: .object([
                "roughness": .array([.string("OFF"), .string("WEAK"), .string("STRONG")]),
                "size": .array([.string("SMALL"), .string("LARGE")])
            ]), minimum: nil, maximum: nil, step: nil
        )
        let shift = CameraCapabilityTransport(
            id: "shift", key: "white_balance_shift", displayName: "White Balance Shift", valueType: "object",
            allowedValues: .object(["axes": .array([.string("warm_cool"), .string("green_magenta")])]),
            minimum: -9, maximum: 9, step: 1
        )

        let grainField = RecipeScanParser.resolve(
            label: "Grain", rawValue: "Weak Small", capabilities: [grain]
        )
        let shiftField = RecipeScanParser.resolve(
            label: "WB Shift", rawValue: "warm_cool: +2, green_magenta: -4", capabilities: [shift]
        )
        let incompleteShift = RecipeScanParser.resolve(
            label: "WB Shift", rawValue: "warm_cool: +2", capabilities: [shift]
        )

        XCTAssertEqual(grainField.settingValue, .object(["roughness": .string("WEAK"), "size": .string("SMALL")]))
        XCTAssertEqual(shiftField.settingValue, .object(["warm_cool": .number(2), "green_magenta": .number(-4)]))
        XCTAssertEqual(incompleteShift.status, .unsupportedValue)
    }

    func testPhotoDarkroomEditParametersRestoreFromLocalProjectStore() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SimRecipesDarkroom-\(UUID().uuidString)", isDirectory: true)
        let store = PhotoDarkroomStore(directoryURL: directory)
        let source = try makeDarkroomJPEG(includeGPS: false)

        let imported = try await store.importJPEG(source, filename: "street.jpg")
        var edited = imported.project
        edited.edits.exposure = 1.2
        edited.edits.cropScale = 1.4
        edited.edits.straightenDegrees = -2
        try await store.update(edited)

        let restored = try await store.load()
        XCTAssertEqual(restored.first?.edits.exposure, 1.2)
        XCTAssertEqual(restored.first?.edits.cropScale, 1.4)
        XCTAssertEqual(restored.first?.edits.straightenDegrees, -2)
    }

    func testPhotoDarkroomBatchSyncCopiesOnlySelectedAdjustmentGroups() {
        let source = PhotoDarkroomEdits(
            recipeID: "recipe-1", recipeName: "Classic Chrome", exposure: 1,
            contrast: 0.2, saturation: -0.1, cropScale: 1.8, straightenDegrees: 3,
            frame: .white
        )
        let target = PhotoDarkroomEdits(recipeID: "recipe-2", recipeName: "Portra", exposure: -1, cropScale: 1.2)

        let synced = PhotoDarkroomBatchSync.apply(source: source, to: target, selection: [.lightAndColor])

        XCTAssertEqual(synced.recipeID, "recipe-2")
        XCTAssertEqual(synced.exposure, 1)
        XCTAssertEqual(synced.cropScale, 1.2)
        XCTAssertEqual(synced.frame, .white)
    }

    func testPhotoDarkroomExportsCopyWithExplicitGPSMetadataChoiceAndPreservesSource() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SimRecipesDarkroomExport-\(UUID().uuidString)", isDirectory: true)
        let store = PhotoDarkroomStore(directoryURL: directory)
        let original = try makeDarkroomJPEG(includeGPS: true)
        let imported = try await store.importJPEG(original, filename: "location.jpg")
        let sourceURL = await store.sourceURL(for: imported.project)
        let edits = PhotoDarkroomEdits(exposure: 0.5, cropScale: 1.1, frame: .black)
        let renderer = PhotoDarkroomRenderer()

        let privateExport = try await renderer.export(sourceURL: sourceURL, edits: edits, preservingMetadata: false)
        let privateSource = try XCTUnwrap(CGImageSourceCreateWithURL(privateExport as CFURL, nil))
        let privateProperties = CGImageSourceCopyPropertiesAtIndex(privateSource, 0, nil) as? [CFString: Any]
        XCTAssertNil(privateProperties?[kCGImagePropertyGPSDictionary])

        let metadataExport = try await renderer.export(sourceURL: sourceURL, edits: edits, preservingMetadata: true)
        let metadataSource = try XCTUnwrap(CGImageSourceCreateWithURL(metadataExport as CFURL, nil))
        let metadataProperties = CGImageSourceCopyPropertiesAtIndex(metadataSource, 0, nil) as? [CFString: Any]
        XCTAssertNotNil(metadataProperties?[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(try Data(contentsOf: sourceURL), original)
        XCTAssertNotEqual(privateExport, sourceURL)
    }

    func testPhotoDarkroomImportSkipsDuplicateJPEGs() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SimRecipesDarkroomDuplicates-\(UUID().uuidString)", isDirectory: true)
        let store = PhotoDarkroomStore(directoryURL: directory)
        let image = try makeDarkroomJPEG(includeGPS: false)

        let first = try await store.importJPEG(image, filename: "first.jpg")
        let duplicate = try await store.importJPEG(image, filename: "second.jpg")

        XCTAssertFalse(first.wasDuplicate)
        XCTAssertTrue(duplicate.wasDuplicate)
        XCTAssertEqual(first.project.id, duplicate.project.id)
    }

    private func makeDarkroomJPEG(includeGPS: Bool) throws -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 120)).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 180, height: 120))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if includeGPS {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 37.33,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 122.03,
                kCGImagePropertyGPSLongitudeRef: "W"
            ] as [CFString: Any]
        }
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func scanTestCapabilities() -> [CameraCapabilityTransport] {
        [
            CameraCapabilityTransport(
                id: "film", key: "film_simulation", displayName: "Film Simulation", valueType: "enum",
                allowedValues: .array([.string("Classic Chrome"), .string("Provia")]), minimum: nil, maximum: nil, step: nil
            ),
            CameraCapabilityTransport(
                id: "grain", key: "grain_effect", displayName: "Grain Effect", valueType: "enum",
                allowedValues: .array([.string("Off"), .string("Weak"), .string("Strong")]), minimum: nil, maximum: nil, step: nil
            ),
            CameraCapabilityTransport(
                id: "highlight", key: "highlight_tone", displayName: "Highlight Tone", valueType: "integer",
                allowedValues: nil, minimum: -4, maximum: 4, step: 1
            )
        ]
    }
}

/// Throwaway: renders the real screens with synthetic data and writes PNG files.
@MainActor
final class ReadmeScreenshotTests: XCTestCase {
    private final class SampleClient: APIClient {
        var feed: [RecipeTransport] = []
        var library: [RecipeTransport] = []
        var photos: [String: Data] = [:]
        var camera: SupportedCameraTransport!

        func send<Response: Decodable>(_ request: APIRequest, responseType: Response.Type) async throws -> Response {
            func page(_ recipes: [RecipeTransport]) -> RecipePageTransport {
                RecipePageTransport(
                    data: recipes,
                    meta: RecipePageMetadata(currentPage: 1, lastPage: 1, perPage: 20, total: recipes.count),
                    links: nil
                )
            }
            let payload: Any
            switch request.path {
            case "cameras": payload = APIResponse(data: [camera!])
            case "categories": payload = APIResponse(data: [CategoryTransport(id: "street", name: "Street", slug: "street")])
            case "recipes":
                payload = page(request.queryItems.contains { $0.value == "personal" } ? library : feed)
            case let path where path.hasSuffix("/capabilities"): payload = APIResponse(data: camera.capabilities)
            case let path where path.hasSuffix("/similar"): payload = APIResponse(data: Array(feed.dropFirst()))
            default: throw APIClientError.invalidResponse
            }
            guard let response = payload as? Response else { throw APIClientError.invalidResponse }
            return response
        }

        func download(_ request: APIRequest) async throws -> Data {
            guard let id = request.path.split(separator: "/").last, let data = photos[String(id)] else {
                throw APIClientError.invalidResponse
            }
            return data
        }
    }

    func testCaptureScreens() async throws {
        UserDefaults.standard.set(true, forKey: "simrecipes.onboarding.completed")
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let photo = try XCTUnwrap(UIImage(contentsOfFile: root.appendingPathComponent("backend/public/images/example-street.jpg").path))
        let keys = ["film_simulation", "dynamic_range", "grain_effect", "white_balance_shift", "highlight_tone", "shadow_tone", "color", "sharpness"]
        let capabilities = keys.map {
            CameraCapabilityTransport(
                id: $0, key: $0, displayName: $0.replacingOccurrences(of: "_", with: " ").capitalized,
                valueType: "number", allowedValues: nil, minimum: nil, maximum: nil, step: nil
            )
        }
        let client = SampleClient()
        client.camera = SupportedCameraTransport(
            id: "fujifilm-x-s20", manufacturer: "Fujifilm", name: "Fujifilm X-S20", slug: "fujifilm-x-s20", capabilities: capabilities
        )

        func settings(_ simulation: String, highlight: Double, shadow: Double, color: Double?) -> [RecipeSettingTransport] {
            var result = [
                RecipeSettingTransport(key: "film_simulation", value: .string(simulation)),
                RecipeSettingTransport(key: "dynamic_range", value: .string("200%")),
                RecipeSettingTransport(key: "highlight_tone", value: .number(highlight)),
                RecipeSettingTransport(key: "shadow_tone", value: .number(shadow))
            ]
            if let color { result.append(RecipeSettingTransport(key: "color", value: .number(color))) }
            return result
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("samples", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func recipe(
            _ id: String, _ name: String, _ look: String, _ description: String, _ tags: [String],
            _ context: RecipeExampleContext, _ crop: CGRect, _ values: [RecipeSettingTransport], _ counts: (Int, Int, Int)
        ) async throws -> RecipeTransport {
            let cropped = UIImage(cgImage: try XCTUnwrap(photo.cgImage?.cropping(to: crop)))
            let data = try XCTUnwrap(cropped.jpegData(compressionQuality: 0.95))
            let rendered = try await RecipePreviewEngine().render(imageData: data, settings: values, capabilities: capabilities).imageData
            client.photos["\(id)-photo"] = rendered
            let url = directory.appendingPathComponent("\(id).jpg")
            try rendered.write(to: url)
            return RecipeTransport(
                id: id, name: name, description: description, styleRecommendation: look,
                cameraModelID: "fujifilm-x-s20", cameraModelName: "Fujifilm X-S20", lens: "XF 23mm F2",
                categories: ["Street"], tags: tags, isPublished: true, provenance: nil,
                updatedAt: Date().addingTimeInterval(-Double(counts.0) * 60), settings: values,
                images: [RecipeImageTransport(id: "\(id)-photo", url: url, derivativeURLs: [:], processingStatus: "ready", exampleContext: context)],
                author: RecipeAuthorTransport(id: "demo", name: "Demo Photographer", username: "demo"),
                publishedAt: Date().addingTimeInterval(-3 * 86_400),
                viewsCount: counts.0, likesCount: counts.1, downloadsCount: counts.2
            )
        }
        client.feed = [
            try await recipe(
                "sample-blue-hour", "Blue Hour Lanterns", "Warm windows against a cool evening sky",
                "A sample recipe for quiet streets after sunset.", ["bluehour", "street", "travel"],
                RecipeExampleContext(subjects: ["street"], lighting: ["blue_hour"], looks: ["warm"]),
                CGRect(x: 0, y: 560, width: 1122, height: 748),
                settings("CLASSIC CHROME", highlight: -1, shadow: 1, color: 2), (128, 24, 9)
            ),
            try await recipe(
                "sample-silver", "Silver Cobblestone", "High-contrast black and white for wet streets",
                "A sample monochrome recipe.", ["monochrome", "architecture"],
                RecipeExampleContext(subjects: ["architecture"], lighting: ["low_light"], looks: ["monochrome"]),
                CGRect(x: 480, y: 280, width: 642, height: 428),
                [RecipeSettingTransport(key: "film_simulation", value: .string("ACROS"))], (96, 17, 6)
            ),
            try await recipe(
                "sample-cinema", "Soft Evening Cinema", "Muted color with gentle contrast",
                "A sample recipe with a soft look.", ["cinematic", "muted"],
                RecipeExampleContext(subjects: ["travel"], lighting: ["artificial"], looks: ["cinematic", "muted"]),
                CGRect(x: 130, y: 310, width: 540, height: 360),
                settings("ETERNA/CINEMA", highlight: -1, shadow: -1, color: -2), (74, 11, 4)
            )
        ]
        let extra = RecipeExampleContext(subjects: ["street"], lighting: ["blue_hour"], looks: ["neutral"])
        client.library = client.feed + [
            try await recipe("sample-village", "Old Town Neutral", "Natural color", "A sample recipe.", ["travel"], extra,
                CGRect(x: 520, y: 520, width: 480, height: 320), settings("REALA ACE", highlight: 0, shadow: 0, color: 0), (60, 8, 3)),
            try await recipe("sample-garden", "Garden Wall Vivid", "Strong color", "A sample recipe.", ["vivid"], extra,
                CGRect(x: 760, y: 680, width: 362, height: 242), settings("VELVIA", highlight: 0, shadow: 1, color: 1), (50, 7, 2)),
            try await recipe("sample-window", "Window Light Negative", "Warm negative look", "A sample recipe.", ["warm"], extra,
                CGRect(x: 200, y: 620, width: 420, height: 280), settings("CLASSIC NEG", highlight: 0, shadow: 0, color: 1), (40, 5, 1))
        ]

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        window.makeKeyAndVisible()

        func rootView(signedIn: Bool) throws -> RootView {
            let credentials = MemoryCredentialStore()
            if signedIn {
                credentials.data = try JSONEncoder().encode(AuthSession(
                    token: "sample", expiresAt: nil, user: AuthenticatedUser(id: "demo", name: "Demo Photographer", email: nil)
                ))
            }
            let auth = AuthService(apiClient: client, credentialStore: credentials)
            return RootView(
                authService: auth, profileService: ProfileService(authService: auth), apiClient: client,
                localStore: try LocalRecipeStore(inMemory: true), cameraService: StubCameraService()
            )
        }

        window.rootViewController = UIHostingController(rootView: try rootView(signedIn: false))
        try await Task.sleep(for: .seconds(5))
        try shoot(window, "explore")
        if let list = find(UICollectionView.self, in: window) {
            list.delegate?.collectionView?(list, didSelectItemAt: IndexPath(item: 0, section: 0))
            try await Task.sleep(for: .seconds(4))
            try shoot(window, "detail-pushed")
            for scroll in scrollViews(in: window) where scroll.contentSize.height > scroll.bounds.height && !(scroll is UICollectionView) {
                scroll.setContentOffset(CGPoint(x: 0, y: 560), animated: false)
            }
            try await Task.sleep(for: .seconds(2))
            try shoot(window, "detail-settings")
        }

        let repository = RecipeRepository(apiClient: client, localStore: try LocalRecipeStore(inMemory: true))
        let recipeDetail = client.feed[0]
        window.rootViewController = UIHostingController(rootView: NavigationStack {
            RecipeDetailView(
                recipe: recipeDetail, similarRecipesRepository: repository,
                capabilityService: CameraCapabilityService(apiClient: client)
            )
        }.glassNavigationChrome())
        try await Task.sleep(for: .seconds(4))
        try shoot(window, "detail")

        window.rootViewController = UIHostingController(rootView: try rootView(signedIn: true))
        try await Task.sleep(for: .seconds(3))
        if let tabs = controller(UITabBarController.self, in: window.rootViewController) {
            tabs.selectedIndex = 1
            if let selected = tabs.selectedViewController { tabs.delegate?.tabBarController?(tabs, didSelect: selected) }
            try await Task.sleep(for: .seconds(5))
            try shoot(window, "library")
        }

        let store = PhotoDarkroomStore()
        let source = try Data(contentsOf: root.appendingPathComponent("backend/public/images/example-street.jpg"))
        var project = try await store.importJPEG(source, filename: "example-street.jpg").project
        project.edits.recipeID = recipeDetail.id
        project.edits.recipeName = recipeDetail.name
        project.edits.recipeSettings = recipeDetail.settings
        project.edits.capabilities = capabilities
        project.edits.exposure = 0.4
        project.edits.temperature = 8
        try await store.update(project)
        window.rootViewController = UIHostingController(rootView: PhotoDarkroomView(
            recipes: client.feed, loadCapabilities: { _ in capabilities }
        ))
        try await Task.sleep(for: .seconds(6))
        try shoot(window, "darkroom")
        if let list = find(UICollectionView.self, in: window) {
            list.setContentOffset(CGPoint(x: 0, y: 330), animated: false)
            try await Task.sleep(for: .seconds(2))
            try shoot(window, "darkroom-scrolled")
        }
    }

    private func shoot(_ window: UIWindow, _ name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let output = URL(fileURLWithPath: "/tmp/readme-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: output.appendingPathComponent("\(name).png"))
    }

    private func scrollViews(in view: UIView) -> [UIScrollView] {
        ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let match = find(type, in: sub) { return match } }
        return nil
    }

    private func controller<T: UIViewController>(_ type: T.Type, in parent: UIViewController?) -> T? {
        guard let parent else { return nil }
        if let match = parent as? T { return match }
        for child in parent.children { if let match = controller(type, in: child) { return match } }
        return nil
    }
}
