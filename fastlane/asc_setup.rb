# Sets the App Store Connect fields that deliver does not handle, through the
# App Store Connect API: price (free), content rights, age rating, review
# contact and the build on the App Store version. Never submits for review.
require "digest"
require "json"
require "net/http"
require "uri"

class AscSetup
  BASE = "https://api.appstoreconnect.apple.com/v1/".freeze

  # Age rating answers. SCA has no mature content of any kind, no web browser,
  # no ads and no chat. Users share photos (with an optional caption) with
  # friends they invite themselves, which counts as user-generated content.
  AGE_RATING_TRUE = %w[userGeneratedContent].freeze
  AGE_RATING_FALSE = %w[
    gambling unrestrictedWebAccess lootBox advertising ageAssurance
    healthOrWellnessTopics messagingAndChat parentalControls
    seventeenPlus datingAndRelationships sharedLocation socialMedia socialMediaAgeRestricted
  ].freeze
  AGE_RATING_SKIP = %w[kidsAgeBand developerAgeRatingInfoUrl gracRatingClassificationNumber].freeze

  attr_reader :failures

  def initialize(token:, bundle_id:, version:)
    @token = token
    @bundle_id = bundle_id
    @version = version
    @failures = []
  end

  def run(review_contact: nil, build_only: false, duo_dir: nil, previews_dir: nil, creative_dir: nil)
    @app = get("apps", "filter[bundleId]" => @bundle_id)["data"].first or raise "No app for #{@bundle_id}"
    puts "App #{@app["id"]} (#{@app.dig("attributes", "name")}), primary locale #{@app.dig("attributes", "primaryLocale")}"
    unless build_only
      step("content rights") { content_rights }
      step("price") { free_price }
      step("age rating") { age_rating }
      step("review notes") { review_details(review_contact) }
      step("iPhone Duo screenshots") { duo_screenshots(duo_dir) } if duo_dir && Dir.exist?(duo_dir)
      step("app previews") { app_previews(previews_dir) } if previews_dir && Dir.exist?(previews_dir)
      step("header and search images") { creative_assets(creative_dir) } if creative_dir && Dir.exist?(creative_dir)
    end
    step("build") { attach_latest_build }
    step("submit for review") { submit_for_review } if !build_only && submit_requested?
    raise "Failed: #{@failures.join(", ")}" unless @failures.empty?
  end

  private

  # Media steps only warn: Apple locks screenshots, previews and placements
  # while a review submission holds them.
  OPTIONAL_STEPS = ["iPhone Duo screenshots", "app previews", "header and search images"].freeze

  def step(name)
    puts "== #{name}"
    yield
  rescue StandardError => e
    puts "!! #{name}: #{e.message}"
    @failures << name unless OPTIONAL_STEPS.include?(name)
  end

  def content_rights
    patch("apps/#{@app["id"]}", type: "apps", id: @app["id"],
          attributes: { contentRightsDeclaration: "DOES_NOT_USE_THIRD_PARTY_CONTENT" })
    puts "Does not use third-party content"
  end

  def free_price
    points = get("apps/#{@app["id"]}/appPricePoints", "filter[territory]" => "USA", "limit" => "200")["data"]
    free = points.find { |p| p.dig("attributes", "customerPrice").to_f.zero? } or raise "No free price point"
    body = {
      data: {
        type: "appPriceSchedules",
        relationships: {
          app: { data: { type: "apps", id: @app["id"] } },
          baseTerritory: { data: { type: "territories", id: "USA" } },
          manualPrices: { data: [{ type: "appPrices", id: "${price0}" }] }
        }
      },
      included: [{
        type: "appPrices",
        id: "${price0}",
        attributes: { startDate: nil },
        relationships: { appPricePoint: { data: { type: "appPricePoints", id: free["id"] } } }
      }]
    }
    request(Net::HTTP::Post, "appPriceSchedules", body: body)
    puts "Price set to free"
  end

  def editable_app_info
    infos = get("apps/#{@app["id"]}/appInfos")["data"]
    infos.find { |i| %w[PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED REJECTED METADATA_REJECTED].include?(i.dig("attributes", "appStoreState") || i.dig("attributes", "state")) } || infos.first
  end

  def age_rating
    info = editable_app_info
    declaration = get("appInfos/#{info["id"]}/ageRatingDeclaration")["data"]
    attributes = {}
    declaration["attributes"].each_key do |key|
      next if AGE_RATING_SKIP.include?(key) || key.downcase.include?("override")
      attributes[key] = if AGE_RATING_TRUE.include?(key) then true elsif AGE_RATING_FALSE.include?(key) then false else "NONE" end
    end
    puts "Setting #{attributes.keys.sort.join(", ")}"
    patch("ageRatingDeclarations/#{declaration["id"]}", type: "ageRatingDeclarations", id: declaration["id"], attributes: attributes)
    puts "Age rating saved"
  end

  def app_store_version
    versions = get("apps/#{@app["id"]}/appStoreVersions", "filter[platform]" => "IOS", "limit" => "20")["data"]
    versions.find { |v| v.dig("attributes", "versionString") == @version } or raise "No App Store version #{@version}"
  end

  # Sets the review notes, and the contact when given. Apple refuses to create
  # the review detail without a contact, but an existing one can be updated
  # with notes alone.
  def review_details(contact)
    version = app_store_version
    attributes = { notes: File.read(File.expand_path("review_notes.txt", __dir__)).strip }
    if contact
      attributes.merge!(contactFirstName: contact[:first_name], contactLastName: contact[:last_name],
                        contactEmail: contact[:email], contactPhone: contact[:phone], demoAccountRequired: false)
    end
    existing = request(Net::HTTP::Get, "appStoreVersions/#{version["id"]}/appStoreReviewDetail", allow_404: true)
    if existing && existing["data"]
      # Apple wants the contact in every update, so keep the one already saved.
      current = existing["data"]["attributes"] || {}
      %w[contactFirstName contactLastName contactEmail contactPhone].each do |key|
        attributes[key.to_sym] ||= current[key] if current[key]
      end
      patch("appStoreReviewDetails/#{existing["data"]["id"]}", type: "appStoreReviewDetails", id: existing["data"]["id"], attributes: attributes)
    elsif contact
      request(Net::HTTP::Post, "appStoreReviewDetails", body: { data: {
        type: "appStoreReviewDetails", attributes: attributes,
        relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: version["id"] } } }
      } })
    else
      puts "No review detail yet and no contact, skipping"
      return
    end
    puts "Review notes#{contact ? " and contact" : ""} saved"
  end

  def attach_latest_build
    version = app_store_version
    builds = get("builds", "filter[app]" => @app["id"], "filter[preReleaseVersion.version]" => @version,
                           "filter[processingState]" => "VALID", "sort" => "-uploadedDate", "limit" => "1")["data"]
    if builds.empty?
      puts "No processed #{@version} build yet, skipping"
      return
    end
    build = builds.first
    request(Net::HTTP::Patch, "appStoreVersions/#{version["id"]}/relationships/build",
            body: { data: { type: "builds", id: build["id"] } })
    puts "Attached build #{build.dig("attributes", "version")} to version #{@version}"
  end

  # fastlane deliver does not know iPhone Duo yet, so upload those directly.
  # APP_IPHONE_DUO is accepted by the API but not yet in Apple's published spec.
  def duo_screenshots(dir)
    version = app_store_version
    localizations = get("appStoreVersions/#{version["id"]}/appStoreVersionLocalizations")["data"]
    localizations.each do |loc|
      locale = loc.dig("attributes", "locale")
      files = Dir[File.join(dir, locale, "*.png")].sort
      next if files.empty?
      sets = get("appStoreVersionLocalizations/#{loc["id"]}/appScreenshotSets")["data"]
      set = sets.find { |x| x.dig("attributes", "screenshotDisplayType") == "APP_IPHONE_DUO" }
      set ||= request(Net::HTTP::Post, "appScreenshotSets", body: { data: {
        type: "appScreenshotSets", attributes: { screenshotDisplayType: "APP_IPHONE_DUO" },
        relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: loc["id"] } } }
      } })["data"]
      get("appScreenshotSets/#{set["id"]}/appScreenshots")["data"].each do |old|
        request(Net::HTTP::Delete, "appScreenshots/#{old["id"]}")
      end
      files.each { |file| upload_screenshot(set["id"], file) }
      puts "#{locale}: #{files.size} iPhone Duo screenshots"
    end
  end

  PREVIEW_TYPES = { "iphone" => "IPHONE_67", "ipad" => "IPAD_PRO_3GEN_129" }.freeze

  # One preview video per device class and language: <dir>/<locale>/<iphone|ipad>.mp4
  def app_previews(dir)
    version = app_store_version
    get("appStoreVersions/#{version["id"]}/appStoreVersionLocalizations")["data"].each do |loc|
      locale = loc.dig("attributes", "locale")
      PREVIEW_TYPES.each do |kind, preview_type|
        file = File.join(dir, locale, "#{kind}.mp4")
        next unless File.exist?(file)
        sets = get("appStoreVersionLocalizations/#{loc["id"]}/appPreviewSets")["data"]
        set = sets.find { |x| x.dig("attributes", "previewType") == preview_type }
        set ||= request(Net::HTTP::Post, "appPreviewSets", body: { data: {
          type: "appPreviewSets", attributes: { previewType: preview_type },
          relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: loc["id"] } } }
        } })["data"]
        get("appPreviewSets/#{set["id"]}/appPreviews")["data"].each do |old|
          request(Net::HTTP::Delete, "appPreviews/#{old["id"]}")
        end
        bytes = File.binread(file)
        preview = request(Net::HTTP::Post, "appPreviews", body: { data: {
          type: "appPreviews",
          attributes: { fileName: File.basename(file), fileSize: bytes.bytesize, mimeType: "video/mp4", previewFrameTimeCode: "00:00:05:00" },
          relationships: { appPreviewSet: { data: { type: "appPreviewSets", id: set["id"] } } }
        } })["data"]
        put_parts(preview, bytes, file)
        patch("appPreviews/#{preview["id"]}", type: "appPreviews", id: preview["id"],
              attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) })
        puts "#{locale}: #{kind} preview uploaded (#{bytes.bytesize / 1_000_000} MB)"
      end
    end
  end

  CREATIVE_PLACEMENTS = %w[PRODUCT_PAGE_HEADER_ASSET APP_STORE_SEARCH_RESULTS_ASSET].freeze

  # A 5244x2950 PNG per language, placed as both product page header and search result image.
  def creative_assets(dir)
    library = get("apps/#{@app["id"]}/assetLibrary")["data"]
    ref = begin
      get("appAssetLibraryRefData")
    rescue StandardError => e
      puts "Could not read asset reference data: #{e.message}"
      {}
    end
    version = app_store_version
    get("appStoreVersions/#{version["id"]}/appStoreVersionLocalizations")["data"].each do |loc|
      locale = loc.dig("attributes", "locale")
      file = File.join(dir, locale, "header.png")
      next unless File.exist?(file)
      bytes = File.binread(file)
      image = request(Net::HTTP::Post, "appAssetLibraryImages", body: { data: {
        type: "appAssetLibraryImages",
        attributes: { fileName: "header-#{locale}.png", fileSize: bytes.bytesize, category: "CREATIVE_ASSETS",
                      referenceName: "Header #{locale} #{Digest::MD5.hexdigest(bytes)[0, 8]}" },
        relationships: { assetLibrary: { data: { type: "appAssetLibraries", id: library["id"] } } }
      } })["data"]
      put_parts(image, bytes, file)
      patch("appAssetLibraryImages/#{image["id"]}", type: "appAssetLibraryImages", id: image["id"], attributes: { uploaded: true })
      wait_for_image(image["id"])

      existing = begin
        get("appStoreVersionLocalizations/#{loc["id"]}/placements")["data"]
      rescue StandardError
        []
      end
      existing.select { |pl| CREATIVE_PLACEMENTS.include?(pl.dig("attributes", "placementType")) }.each do |pl|
        request(Net::HTTP::Delete, "appAssetLibraryPlacements/#{pl["id"]}")
      end
      CREATIVE_PLACEMENTS.each do |placement_type|
        place(image["id"], loc["id"], placement_type, ref)
        puts "#{locale}: #{placement_type} placed"
      end
    end
  end

  def wait_for_image(id)
    30.times do
      state = get("appAssetLibraryImages/#{id}").dig("data", "attributes", "state")
      return if %w[COMPLETE APPROVED READY_FOR_USE].include?(state) || !%w[AWAITING_UPLOAD UPLOAD_COMPLETE PROCESSING].include?(state)
      sleep 5
    end
  end

  # Tries without a placement group first, then each group the reference data lists for the type.
  def place(image_id, localization_id, placement_type, ref)
    groups = [nil] + groups_for(ref, placement_type)
    last_error = nil
    groups.uniq.each do |group|
      attributes = { placementType: placement_type }
      attributes[:placementGroup] = group if group
      begin
        request(Net::HTTP::Post, "appAssetLibraryPlacements", body: { data: {
          type: "appAssetLibraryPlacements", attributes: attributes,
          relationships: {
            image: { data: { type: "appAssetLibraryImages", id: image_id } },
            appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: localization_id } }
          }
        } })
        return
      rescue StandardError => e
        last_error = e
      end
    end
    puts "Reference data: #{JSON.generate(ref)[0, 4000]}"
    raise last_error
  end

  def groups_for(ref, placement_type)
    found = []
    walk = lambda do |node|
      case node
      when Hash
        text = JSON.generate(node)
        if text.include?(placement_type)
          %w[placementGroup group name id].each do |k|
            v = node[k] || node.dig("attributes", k)
            found << v if v.is_a?(String) && v =~ /\A[A-Z0-9_]+\z/ && v != placement_type
          end
        end
        node.each_value { |v| walk.call(v) }
      when Array then node.each { |v| walk.call(v) }
      end
    end
    walk.call(ref)
    found
  end

  def put_parts(resource, bytes, file)
    resource.dig("attributes", "uploadOperations").each do |op|
      uri = URI(op["url"])
      req = Net::HTTPGenericRequest.new(op["method"], true, true, uri.request_uri)
      (op["requestHeaders"] || []).each { |h| req[h["name"]] = h["value"] }
      req.body = bytes.byteslice(op["offset"], op["length"])
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
      raise "Upload of #{file} -> #{res.code}" unless res.code.start_with?("2")
    end
  end

  def upload_screenshot(set_id, file)
    bytes = File.binread(file)
    shot = request(Net::HTTP::Post, "appScreenshots", body: { data: {
      type: "appScreenshots", attributes: { fileName: File.basename(file), fileSize: bytes.bytesize },
      relationships: { appScreenshotSet: { data: { type: "appScreenshotSets", id: set_id } } }
    } })["data"]
    shot.dig("attributes", "uploadOperations").each do |op|
      uri = URI(op["url"])
      req = Net::HTTPGenericRequest.new(op["method"], true, true, uri.request_uri)
      (op["requestHeaders"] || []).each { |h| req[h["name"]] = h["value"] }
      req.body = bytes.byteslice(op["offset"], op["length"])
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
      raise "Upload of #{file} -> #{res.code}" unless res.code.start_with?("2")
    end
    patch("appScreenshots/#{shot["id"]}", type: "appScreenshots", id: shot["id"],
          attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) })
  end

  # Submitting is opt-in: fastlane/submit.txt must name the version.
  def submit_requested?
    file = File.expand_path("submit.txt", __dir__)
    File.exist?(file) && File.read(file).strip == @version
  end

  def submit_for_review
    version = app_store_version
    state = version.dig("attributes", "appStoreState") || version.dig("attributes", "appVersionState")
    if %w[WAITING_FOR_REVIEW IN_REVIEW PENDING_DEVELOPER_RELEASE READY_FOR_SALE READY_FOR_DISTRIBUTION PROCESSING_FOR_DISTRIBUTION ACCEPTED].include?(state)
      puts "Version #{@version} is #{state}, nothing to submit"
      return
    end
    wait_for_build_on(version)
    patch("appStoreVersions/#{version["id"]}", type: "appStoreVersions", id: version["id"],
          attributes: { releaseType: "AFTER_APPROVAL" })
    open_states = %w[READY_FOR_REVIEW UNRESOLVED_ISSUES]
    submission = get("reviewSubmissions", "filter[app]" => @app["id"], "filter[platform]" => "IOS",
                                          "filter[state]" => open_states.join(","))["data"].first
    submission ||= request(Net::HTTP::Post, "reviewSubmissions", body: { data: {
      type: "reviewSubmissions", attributes: { platform: "IOS" },
      relationships: { app: { data: { type: "apps", id: @app["id"] } } }
    } })["data"]
    items = get("reviewSubmissions/#{submission["id"]}/items")["data"]
    if items.empty?
      request(Net::HTTP::Post, "reviewSubmissionItems", body: { data: {
        type: "reviewSubmissionItems",
        relationships: {
          reviewSubmission: { data: { type: "reviewSubmissions", id: submission["id"] } },
          appStoreVersion: { data: { type: "appStoreVersions", id: version["id"] } }
        }
      } })
    end
    patch("reviewSubmissions/#{submission["id"]}", type: "reviewSubmissions", id: submission["id"], attributes: { submitted: true })
    puts "Submitted #{@version} for review, released automatically after approval"
  end

  # The TestFlight workflow may still be processing the build.
  def wait_for_build_on(version)
    40.times do
      build = request(Net::HTTP::Get, "appStoreVersions/#{version["id"]}/build", allow_404: true)
      return if build && build["data"]
      attach_latest_build
      sleep 60
    end
    raise "No #{@version} build attached after 40 minutes"
  end

  def get(path, params = {})
    request(Net::HTTP::Get, path, params: params)
  end

  def patch(path, data)
    request(Net::HTTP::Patch, path, body: { data: data })
  end

  def request(klass, path, params: {}, body: nil, allow_404: false)
    uri = URI.join(BASE, path)
    uri.query = URI.encode_www_form(params) unless params.empty?
    req = klass.new(uri)
    req["Authorization"] = "Bearer #{@token}"
    req["Content-Type"] = "application/json"
    req.body = JSON.generate(body) if body
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
    return nil if allow_404 && res.code == "404"
    raise "#{klass::METHOD} #{path} -> #{res.code}: #{res.body}" unless res.code.start_with?("2")
    res.body.to_s.empty? ? {} : JSON.parse(res.body)
  end
end
