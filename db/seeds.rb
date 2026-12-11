# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).

seed_updates_allowed = Rails.env.development? || Rails.env.test?

user = nil
if seed_updates_allowed
  # Create or reset test user with properly hashed password
  user = User.find_or_initialize_by(email: "test@example.com")
  user.update!(
    email: "test@example.com",
    password: "testpassword123",
    password_confirmation: "testpassword123",
    full_name: "Test Admin",
    role: "admin",
    confirmed_at: Time.current,
    confirmation_token: nil,
    confirmation_sent_at: nil,
    unconfirmed_email: nil
  )

  puts "✓ Test admin user created: test@example.com / testpassword123"
else
  user = User.find_by(email: "test@example.com")
end

static_pages_path = Rails.root.join("db/static_pages.yml")
seeded_pages = 0

if File.exist?(static_pages_path)
  static_pages = YAML.safe_load_file(static_pages_path) || []

  static_pages.each do |page_data|
    next unless page_data.is_a?(Hash)

    slug = page_data["slug"].to_s.strip
    title = page_data["title"].to_s.strip
    content = page_data["content"].to_s.strip

    next if slug.blank? || title.blank? || content.blank?

    page = Page.find_or_initialize_by(slug: slug)
    should_save = page.new_record? || seed_updates_allowed
    next unless should_save

    page.assign_attributes(
      title: title,
      content_html: "<p>#{ERB::Util.html_escape(content)}</p>"
    )
    next unless page.new_record? || page.changed?

    page.save!
    puts "✓ Page upserted: #{slug}"
    seeded_pages += 1
  end
end

Page.find_by(slug: "sponsors")&.destroy! if seed_updates_allowed

puts "✓ Seeded #{seeded_pages} static content pages"

legal_pages = [
  { slug: "privacy", title: "Privacy", content: "This policy explains what registration data we collect, how we use it for congress operations, and how you can request correction or removal." },
  { slug: "terms-and-conditions", title: "Terms and conditions", content: "By registering, you agree to the event participation rules, code of conduct, payment terms, and cancellation conditions published by the organizers." },
  { slug: "copyright", title: "Copyright", content: "Unless otherwise noted, website text and media are provided for congress information purposes and may not be republished without permission." },
  { slug: "faq", title: "FAQ", content: "The FAQ covers registration timelines, visa invitation letters, accommodation choices, side-event signups, and on-site support." }
]

legal_pages.each do |legal_page|
  page = Page.find_or_initialize_by(slug: legal_page[:slug])
  should_save = page.new_record? || seed_updates_allowed
  next unless should_save

  page.assign_attributes(
    title: legal_page[:title],
    content_html: "<p>#{ERB::Util.html_escape(legal_page[:content])}</p>"
  )
  next unless page.new_record? || page.changed?

  page.save!
  puts "✓ Page upserted: #{legal_page[:slug]}"
end

article_seeds = [
  {
    title: "Registration Opens on 1 September",
    content: "Online registration opens on 1 September 2026. Early-bird pricing remains available until 31 March 2027, and all side-event signups can be managed from your participant dashboard."
  },
  {
    title: "Venue and Playing Halls Confirmed",
    content: "The congress will be hosted at the central convention venue with dedicated silent playing halls, analysis corners, and evening social spaces. A detailed floor plan will be published before summer."
  },
  {
    title: "Professional Program Preview",
    content: "This year's pro program includes daily game reviews, evening lectures, and simultaneous games. Session topics and speakers will be announced in batches throughout spring."
  },
  {
    title: "Excursion Day Highlights",
    content: "On excursion day, participants can choose between local city routes, nature trips, and out-of-town cultural visits. Capacity-limited options will open for booking in advance."
  }
]

seeded_articles = 0
article_seeds.each do |article_seed|
  article = Article.find_or_initialize_by(title: article_seed[:title])
  should_save = article.new_record? || seed_updates_allowed
  next unless should_save

  article_user = user || User.where(role: "admin").first || User.first
  next unless article_user

  article.assign_attributes(
    user: article_user,
    content_html: "<p>#{ERB::Util.html_escape(article_seed[:content])}</p>"
  )
  next unless article.new_record? || article.changed?

  article.save!
  seeded_articles += 1
end

puts "✓ Seeded #{seeded_articles} news articles"

if seed_updates_allowed && user
  newsletter_title = "Newsletter: A Week of Go in Scotland"
  newsletter_images = [
    ["EGC2027-goborddraakje2.jpg", "Go board and congress mascot", "Players gather around the board before the first round.", "right"],
    ["EGC2027-liggenddraakje.jpg", "European Go Congress mascot", "The congress mascot welcomes players from across Europe.", "left"],
    ["EGC2027-schilddraak-zondertekst.png", "Congress dragon emblem", "A keepsake emblem for a memorable summer of Go.", "right"]
  ]
  newsletter_figures = newsletter_images.map do |filename, alt_text, caption, float_side|
    image_path = Rails.root.join("app/assets/images/placeholders", filename)
    blob_key = "seed-newsletter/#{filename}"
    blob = ActiveStorage::Blob.find_by(key: blob_key)
    unless blob
      File.open(image_path) do |image_file|
        blob = ActiveStorage::Blob.create_and_upload!(
          key: blob_key,
          io: image_file,
          filename: filename,
          content_type: Marcel::MimeType.for(Pathname.new(image_path))
        )
      end
    end
    image_src = Rails.application.routes.url_helpers.rails_blob_path(blob, only_path: true)

    <<~HTML.strip
      <figure style="float: #{float_side}; width: 50%; margin: 0 1.5rem 1rem #{float_side == 'left' ? '0' : '1.5rem'};">
        <img src="#{image_src}" alt="#{ERB::Util.html_escape(alt_text)}" style="width: 100%; height: auto;">
        <figcaption style="text-align: center;">#{ERB::Util.html_escape(caption)}</figcaption>
      </figure>
    HTML
  end
  newsletter_content = <<~HTML
    <p>Scotland will welcome Go players from across Europe and beyond for a summer of competition, study, and new friendships. The European Go Congress brings together people of every age and playing strength, from first-time tournament players to professionals and long-time champions.</p>
    #{newsletter_figures[0]}
    <p>Each day offers a full program of games, with the main tournaments at its heart. Players can test their reading and strategy over the board, then review key positions with fellow competitors after the round. Side tournaments offer a change of pace, whether you prefer a quick game, a team event, or a different board size.</p>
    <p>Between rounds, take time to enjoy the setting. Scotland is known for its dramatic landscapes, historic towns, and warm welcome. The congress is a chance to share that experience with visitors and local players alike, and to discover what makes the Go community so welcoming wherever it meets.</p>
    #{newsletter_figures[1]}
    <p>The professional program adds another perspective to the week. Game reviews, lectures, and simultaneous games give participants the chance to learn directly from strong players, ask questions, and see familiar positions in a new light. Sessions are suitable for curious beginners as well as experienced players looking to deepen their understanding.</p>
    #{newsletter_figures[2]}
    <p>There is plenty to enjoy away from the boards too. Meet old friends over a meal, make plans for an excursion, or simply continue a conversation that began during a game. These informal moments are part of the congress tradition and often become some of the most memorable parts of the week.</p>
    <p>We look forward to welcoming you to Scotland. Keep an eye on the schedule and news pages for program updates, and start planning the games, events, and conversations you most want to be part of.</p>
  HTML
  newsletter = Article.find_or_initialize_by(title: newsletter_title)
  newsletter.update!(user: user, content_html: newsletter_content)
end

participant_seeds = [
  { first_name: "Alex", last_name: "Morgan", email: "alex.morgan@example.com", country: "GB", club: "Edinburgh Go Club", rank: "3 dan", gender: "prefer_not_to_say", age_group: "18-49", participant_type: "player" },
  { first_name: "Sofia", last_name: "van Dijk", email: "sofia.vandijk@example.com", country: "NL", club: "Amsterdam Go Club", rank: "2 kyu", gender: "female", age_group: "18-49", participant_type: "player" },
  { first_name: "Min-jun", last_name: "Kim", email: "minjun.kim@example.com", country: "KR", club: "Seoul Baduk Club", rank: "5 dan", gender: "male", age_group: "18-49", participant_type: "player" },
  { first_name: "Jamie", last_name: "Taylor", email: "jamie.taylor@example.com", country: "IE", club: "Dublin Go Club", gender: "non_binary", age_group: "12-17", participant_type: "visitor" }
]

additional_participant_names = %w[Avery Bailey Charlie Dakota Elliott Finley Harper Jordan Morgan Quinn Riley Sasha Taylor]
additional_participant_surnames = %w[Anderson Brown Chen Dubois Eriksson Fischer Garcia Hassan Ivanov Jensen Kowalski Laurent Müller Novak O'Connor Patel Rossi Suzuki]
additional_participant_countries = %w[GB NL KR IE DE FR BE DK SE NO FI IT ES PL CZ UA JP US CA AU]
additional_participant_clubs = [
  "Edinburgh Go Club", "Amsterdam Go Club", "Seoul Baduk Club", "Dublin Go Club", "Berlin Go Club",
  "Paris Go Club", "Brussels Go Club", "Copenhagen Go Club", "Stockholm Go Club", "Helsinki Go Club",
  "Rome Go Club", "Madrid Go Club", "Warsaw Go Club", "Prague Go Club", "Kyiv Go Club"
]
additional_participant_ranks = ["30 kyu", "20 kyu", "10 kyu", "5 kyu", "1 kyu", "1 dan", "3 dan", "5 dan", "7 dan"]
additional_participant_genders = Participant::GENDERS
additional_participant_age_groups = Participant::AGE_GROUPS
additional_participant_attendance_options = Participant::ATTENDANCE_OPTIONS.keys

48.times do |index|
  number = index + 1
  first_name = additional_participant_names[index % additional_participant_names.length]
  last_name = additional_participant_surnames[index % additional_participant_surnames.length]
  participant_seeds << {
    first_name: first_name,
    last_name: "#{last_name}#{number}",
    email: "seed.participant.#{number}@example.com",
    country: additional_participant_countries[index % additional_participant_countries.length],
    club: additional_participant_clubs[index % additional_participant_clubs.length],
    rank: additional_participant_ranks[index % additional_participant_ranks.length],
    gender: additional_participant_genders[index % additional_participant_genders.length],
    age_group: additional_participant_age_groups[index % additional_participant_age_groups.length],
    participant_type: (index.to_i % 4).zero? ? "visitor" : "player",
    attendance_option: additional_participant_attendance_options[index % additional_participant_attendance_options.length],
    phone: "+44#{format('%010d', number)}".then { |phone| (index % 3).zero? ? nil : phone },
    egd_pin: (index % 5).zero? ? nil : format("%08d", 1_000_000 + number)
  }
end

if seed_updates_allowed
  participant_seeds.each do |participant_seed|
    participant_user = User.find_or_initialize_by(email: participant_seed[:email])
    if participant_user.new_record?
      participant_user.assign_attributes(
        password: "testpassword123",
        password_confirmation: "testpassword123",
        full_name: "#{participant_seed[:first_name]} #{participant_seed[:last_name]}",
        role: "regular",
        confirmed_at: Time.current,
      )
      participant_user.save!
    end

    participant = Participant.find_or_initialize_by(email: participant_seed[:email])
    participant_attributes = participant_seed.except(:attendance_option)
    participant.assign_attributes(
      participant_attributes.merge(
        user: participant_user,
        image_use_consent: false
      )
    )
    participant.attendance_option = participant_seed[:attendance_option] if participant_seed[:attendance_option].present?
    participant.save!
  end

  puts "✓ Seeded #{participant_seeds.size} participants"

  notice = Notice.find_or_initialize_by(title: "Welcome to the European Go Congress")
  notice.update!(
    body: "Explore the schedule, meet fellow participants, and check back for the latest congress news.",
    active: true
  )
end

sponsor_seeds = [
  {
    name: "Lenovo",
    website: "https://www.lenovo.com",
    description: "Lenovo supports live pairing displays and on-site connectivity for tournament operations.",
    social_media_links: {
      linkedin: "https://www.linkedin.com/company/lenovo",
      x: "https://x.com/lenovo",
      facebook: "https://www.facebook.com/lenovo",
      instagram: "https://www.instagram.com/lenovo",
      youtube: "https://www.youtube.com/user/lenovovision"
    }
  },
  {
    name: "Lloyds Bank",
    website: "https://www.lloydsbank.com",
    description: "Lloyds Bank is the financial partner for participant services, helping fund youth activities and volunteer support.",
    social_media_links: {
      facebook: "https://www.facebook.com/LloydsBank",
      instagram: "https://www.instagram.com/lloydsbank"
    }
  },
  {
    name: "EarthDay.org",
    website: "https://www.earthday.org",
    description: "EarthDay.org co-sponsors excursion logistics and sustainable transport options during congress week.",
    social_media_links: {
      facebook: "https://www.facebook.com/EarthDayNetwork",
      instagram: "https://www.instagram.com/earthdaynetwork",
      x: "https://x.com/EarthDay",
      linkedin: "https://www.linkedin.com/company/earthdaynetwork",
      youtube: "https://www.youtube.com/user/earthdaynetwork"
    }
  },
  {
    name: "OpenAI",
    website: "https://openai.com",
    description: "OpenAI builds AI tools that help people solve problems and create new things.",
    social_media_links: {
      facebook: "https://www.facebook.com/openai",
      instagram: "https://www.instagram.com/openai",
      x: "https://x.com/OpenAI",
      linkedin: "https://www.linkedin.com/company/openai",
      youtube: "https://www.youtube.com/@OpenAI"
    }
  },
  {
    name: "The British Museum",
    website: "https://www.britishmuseum.org",
    description: "The British Museum brings people together through a collection spanning world history and culture.",
    social_media_links: {
      facebook: "https://www.facebook.com/britishmuseum",
      instagram: "https://www.instagram.com/britishmuseum",
      x: "https://x.com/britishmuseum",
      linkedin: "https://www.linkedin.com/company/the-british-museum",
      youtube: "https://www.youtube.com/user/britishmuseum"
    }
  },
  {
    name: "VisitScotland",
    website: "https://www.visitscotland.com",
    description: "VisitScotland shares the landscapes, culture, and experiences of Scotland with visitors from around the world.",
    social_media_links: {
      facebook: "https://www.facebook.com/VisitScotland",
      instagram: "https://www.instagram.com/visitscotland",
      x: "https://x.com/VisitScotland",
      linkedin: "https://www.linkedin.com/company/visitscotland",
      youtube: "https://www.youtube.com/user/visitscotland"
    }
  },
  {
    name: "BBC",
    website: "https://www.bbc.com",
    description: "The BBC is a public service broadcaster providing news, learning, and entertainment.",
    social_media_links: {
      facebook: "https://www.facebook.com/bbcnews",
      instagram: "https://www.instagram.com/bbcnews",
      x: "https://x.com/BBCNews",
      linkedin: "https://www.linkedin.com/company/bbc",
      youtube: "https://www.youtube.com/user/bbcnews"
    }
  },
  {
    name: "Wikipedia",
    website: "https://www.wikipedia.org",
    description: "Wikipedia is the free encyclopedia that anyone can edit, supported by the Wikimedia Foundation.",
    social_media_links: {
      facebook: "https://www.facebook.com/wikipedia",
      instagram: "https://www.instagram.com/wikipedia",
      x: "https://x.com/Wikipedia",
      linkedin: "https://www.linkedin.com/company/wikimedia-foundation",
      youtube: "https://www.youtube.com/user/wikimediafoundation"
    }
  }
]

placeholder_logo_paths = Dir[Rails.root.join("app/assets/images/placeholders/*").to_s]

seeded_sponsors = 0
sponsor_seeds.each_with_index do |sponsor_seed, index|
  next unless seed_updates_allowed

  sponsor = Sponsor.find_or_initialize_by(name: sponsor_seed[:name])
  should_save = sponsor.new_record? || seed_updates_allowed
  next unless should_save

  sponsor.assign_attributes(
    website: sponsor_seed[:website],
    description: sponsor_seed[:description],
    social_media_links: sponsor_seed[:social_media_links]
  )
  next unless sponsor.new_record? || sponsor.changed?

  sponsor.save!
  seeded_sponsors += 1

  next if sponsor.logo.attached?
  next if placeholder_logo_paths.empty?

  logo_path = placeholder_logo_paths[index % placeholder_logo_paths.size]
  sponsor.logo.attach(
    io: StringIO.new(File.binread(logo_path)),
    filename: File.basename(logo_path),
    content_type: Marcel::MimeType.for(Pathname.new(logo_path))
  )
end

puts "✓ Seeded #{seeded_sponsors} sponsors"

header_menu = Menu.find_or_initialize_by(location: "header")
header_menu.name = "Header Navigation"
header_menu.active = true
header_menu.save!

header_menu.menu_items.destroy_all

create_menu_item = lambda do |menu:, label:, position:, parent: nil, page_slug: nil, url: nil, visible: true, open_in_new_tab: false|
  page = page_slug.present? ? Page.find_by!(slug: page_slug) : nil

  menu.menu_items.create!(
    label: label,
    parent: parent,
    page: page,
    url: url,
    position: position,
    visible: visible,
    open_in_new_tab: open_in_new_tab
  )
end

create_menu_item.call(menu: header_menu, label: "Home", position: 1, url: "/")
create_menu_item.call(menu: header_menu, label: "News", position: 2, url: "/articles")
create_menu_item.call(menu: header_menu, label: "Schedule", position: 3, url: "/schedule")

go_tournaments = create_menu_item.call(menu: header_menu, label: "Go Tournaments", position: 5, url: "#")
%w[
  egc-rules
  european-championship
  main-open
  weekend-tournament
  pandanet
  rapid
  senior
  youth
  pair-go
  marathon-9x9
  marathon-13x13
  blitz
  women
  teams
  tsume-go
  chess-and-go
  beer-and-go
  torus-go
  hexgo
].each_with_index do |slug, index|
  create_menu_item.call(
    menu: header_menu,
    label: Page.find_by!(slug: slug).title,
    position: index + 1,
    parent: go_tournaments,
    page_slug: slug
  )
end

other_activities = create_menu_item.call(menu: header_menu, label: "Other Activities", position: 6, url: "#")
%w[
  opening-ceremony
  group-photo
  egf-meeting
  conference
  prizegivings
  game-reviews
  simultaneous-games
  lectures
  tsume-go-activity
  poker
  other-games
  sport
].each_with_index do |slug, index|
  create_menu_item.call(
    menu: header_menu,
    label: Page.find_by!(slug: slug).title,
    position: index + 1,
    parent: other_activities,
    page_slug: slug
  )
end

excursions = create_menu_item.call(menu: header_menu, label: "Excursions", position: 13, parent: other_activities, url: "#")
%w[
  excursions-organised-local
  excursions-organised-out-of-town
  excursions-diy-local
  excursions-diy-out-of-town
].each_with_index do |slug, index|
  create_menu_item.call(
    menu: header_menu,
    label: Page.find_by!(slug: slug).title,
    position: index + 1,
    parent: excursions,
    page_slug: slug
  )
end

eat_and_drink = create_menu_item.call(menu: header_menu, label: "Eat and Drink", position: 7, url: "#")
create_menu_item.call(menu: header_menu, label: "Go Coins", position: 1, parent: eat_and_drink, page_slug: "go-coins")

meals = create_menu_item.call(menu: header_menu, label: "Meals", position: 2, parent: eat_and_drink, url: "#")
%w[
  vip-dinner
  bbq-saturday
  onsite-meals
  local-restaurants
  local-bars
].each_with_index do |slug, index|
  create_menu_item.call(
    menu: header_menu,
    label: Page.find_by!(slug: slug).title,
    position: index + 1,
    parent: meals,
    page_slug: slug
  )
end

who_is_here = create_menu_item.call(menu: header_menu, label: "Who is here", position: 8, url: "#")
%w[
  participants
  teachers
  shops
  exhibitors
].each_with_index do |slug, index|
  create_menu_item.call(
    menu: header_menu,
    label: Page.find_by!(slug: slug).title,
    position: index + 1,
    parent: who_is_here,
    page_slug: slug
  )
end

create_menu_item.call(menu: header_menu, label: "Sponsors", position: 5, parent: who_is_here, url: "/sponsors")
create_menu_item.call(menu: header_menu, label: "Venue", position: 10, page_slug: "venue")

sleep = create_menu_item.call(menu: header_menu, label: "Sleep", position: 11, url: "#")
%w[
  hotels
  camping
  budget-accommodation
].each_with_index do |slug, index|
  create_menu_item.call(
    menu: header_menu,
    label: Page.find_by!(slug: slug).title,
    position: index + 1,
    parent: sleep,
    page_slug: slug
  )
end

create_menu_item.call(menu: header_menu, label: "Contact", position: 12, page_slug: "contact")

puts "✓ Seeded header menu with #{header_menu.menu_items.count} menu items"

footer_menu = Menu.find_or_initialize_by(location: "footer")
footer_menu.name = "Footer Menu"
footer_menu.active = true
footer_menu.save!

footer_menu.menu_items.destroy_all

[
  ["Privacy", "privacy"],
  ["Terms and conditions", "terms-and-conditions"],
  ["Copyright", "copyright"],
  ["FAQ", "faq"],
  ["Contact", "contact"]
].each_with_index do |(label, slug), index|
  create_menu_item.call(
    menu: footer_menu,
    label: label,
    position: index + 1,
    page_slug: slug
  )
end

puts "✓ Seeded footer menu with #{footer_menu.menu_items.count} menu items"

# Links added to this menu show up in the account dropdown for signed-in users.
# No items are seeded, so existing ones are left untouched for admins to manage.
user_menu = Menu.find_or_initialize_by(location: "user")
if user_menu.new_record?
  user_menu.name = "User Menu"
  user_menu.active = true
end
user_menu.save!

puts "✓ Seeded user menu with #{user_menu.menu_items.count} menu items"

calendar_event_seeds = [
  # Saturday 24th July
  { title: "Jonas Welticke", starts_at: Time.zone.parse("2027-07-24 12:30"), ends_at: Time.zone.parse("2027-07-24 16:00"), color: "#6fa8dc" },
  { title: "BBQ", starts_at: Time.zone.parse("2027-07-24 19:00"), ends_at: Time.zone.parse("2027-07-24 21:00"), color: "#6fa8dc" },
  { title: "Registration", starts_at: Time.zone.parse("2027-07-24 10:00"), ends_at: Time.zone.parse("2027-07-24 17:00"), color: "#b7b7b7" },
  { title: "Opening Ceremony", starts_at: Time.zone.parse("2027-07-24 17:00"), ends_at: Time.zone.parse("2027-07-24 18:30"), color: "#ffd966" },
  { title: "Registration", starts_at: Time.zone.parse("2027-07-24 18:30"), ends_at: Time.zone.parse("2027-07-24 22:00"), color: "#b7b7b7" },
  # Sunday 25th July
  { title: "Registration", starts_at: Time.zone.parse("2027-07-25 09:00"), ends_at: Time.zone.parse("2027-07-25 10:00"), color: "#b7b7b7" },
  { title: "Main Open R1", starts_at: Time.zone.parse("2027-07-25 11:00"), ends_at: Time.zone.parse("2027-07-25 15:30"), color: "#c9daf8" },
  { title: "European Championship R1", starts_at: Time.zone.parse("2027-07-25 11:00"), ends_at: Time.zone.parse("2027-07-25 17:00"), color: "#d5a6bd" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-07-25 13:00"), ends_at: Time.zone.parse("2027-07-25 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-25 14:30"), ends_at: Time.zone.parse("2027-07-25 15:30"), color: "#fff2cc" },
  { title: "Rapid R1", starts_at: Time.zone.parse("2027-07-25 16:00"), ends_at: Time.zone.parse("2027-07-25 17:30"), color: "#00ffff" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-25 16:00"), ends_at: Time.zone.parse("2027-07-25 17:00"), color: "#fff2cc" },
  { title: "VIP Dinner", starts_at: Time.zone.parse("2027-07-25 18:00"), ends_at: Time.zone.parse("2027-07-25 22:00"), color: "#ffd966" },
  { title: "GoDan Blitz All", starts_at: Time.zone.parse("2027-07-25 18:00"), ends_at: Time.zone.parse("2027-07-25 21:30"), color: "#f4cccc" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-07-25 18:00"), ends_at: Time.zone.parse("2027-07-25 20:00"), color: "#b6d7a8" },
  # Monday 26th July
  { title: "(Beer go)", starts_at: Time.zone.parse("2027-07-26 19:30"), ends_at: Time.zone.parse("2027-07-26 20:00"), color: "#6fa8dc" },
  { title: "Main Open R2", starts_at: Time.zone.parse("2027-07-26 10:00"), ends_at: Time.zone.parse("2027-07-26 14:30"), color: "#c9daf8" },
  { title: "European Championship R2", starts_at: Time.zone.parse("2027-07-26 10:00"), ends_at: Time.zone.parse("2027-07-26 16:00"), color: "#d5a6bd" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-07-26 12:00"), ends_at: Time.zone.parse("2027-07-26 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-26 13:30"), ends_at: Time.zone.parse("2027-07-26 14:30"), color: "#fff2cc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-07-26 15:00"), ends_at: Time.zone.parse("2027-07-26 17:30"), color: "#e06666" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-26 15:00"), ends_at: Time.zone.parse("2027-07-26 16:00"), color: "#fff2cc" },
  { title: "Rapid R2", starts_at: Time.zone.parse("2027-07-26 16:00"), ends_at: Time.zone.parse("2027-07-26 17:30"), color: "#00ffff" },
  { title: "EGF Annual General Meeting", starts_at: Time.zone.parse("2027-07-26 18:00"), ends_at: Time.zone.parse("2027-07-26 23:00"), color: "#ffd966" },
  { title: "GoDan Blitz Finals", starts_at: Time.zone.parse("2027-07-26 18:00"), ends_at: Time.zone.parse("2027-07-26 21:30"), color: "#f4cccc" },
  { title: "Senior Tmt R1", starts_at: Time.zone.parse("2027-07-26 18:00"), ends_at: Time.zone.parse("2027-07-26 19:30"), color: "#f4cccc" },
  { title: "Youth tmt R1", starts_at: Time.zone.parse("2027-07-26 18:00"), ends_at: Time.zone.parse("2027-07-26 19:30"), color: "#f4cccc" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-07-26 18:00"), ends_at: Time.zone.parse("2027-07-26 20:00"), color: "#b6d7a8" },
  { title: "Senior Tmt R2", starts_at: Time.zone.parse("2027-07-26 20:30"), ends_at: Time.zone.parse("2027-07-26 22:00"), color: "#f4cccc" },
  { title: "Youth tmt R2", starts_at: Time.zone.parse("2027-07-26 20:30"), ends_at: Time.zone.parse("2027-07-26 22:00"), color: "#f4cccc" },
  # Tuesday 27th July
  { title: "Main Open R3", starts_at: Time.zone.parse("2027-07-27 10:00"), ends_at: Time.zone.parse("2027-07-27 14:30"), color: "#c9daf8" },
  { title: "European Championship R3", starts_at: Time.zone.parse("2027-07-27 10:00"), ends_at: Time.zone.parse("2027-07-27 16:00"), color: "#d5a6bd" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-07-27 12:00"), ends_at: Time.zone.parse("2027-07-27 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-27 13:30"), ends_at: Time.zone.parse("2027-07-27 14:30"), color: "#fff2cc" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-27 15:00"), ends_at: Time.zone.parse("2027-07-27 16:00"), color: "#fff2cc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-07-27 15:00"), ends_at: Time.zone.parse("2027-07-27 17:30"), color: "#e06666" },
  { title: "Rapid R3", starts_at: Time.zone.parse("2027-07-27 16:00"), ends_at: Time.zone.parse("2027-07-27 17:30"), color: "#00ffff" },
  { title: "Senior Tmt R3", starts_at: Time.zone.parse("2027-07-27 18:00"), ends_at: Time.zone.parse("2027-07-27 19:30"), color: "#f4cccc" },
  { title: "Youth tmt R3", starts_at: Time.zone.parse("2027-07-27 18:00"), ends_at: Time.zone.parse("2027-07-27 19:30"), color: "#f4cccc" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-07-27 18:00"), ends_at: Time.zone.parse("2027-07-27 20:00"), color: "#b6d7a8" },
  { title: "Senior Tmt R4", starts_at: Time.zone.parse("2027-07-27 20:30"), ends_at: Time.zone.parse("2027-07-27 22:00"), color: "#f4cccc" },
  { title: "Youth tmt R4", starts_at: Time.zone.parse("2027-07-27 20:30"), ends_at: Time.zone.parse("2027-07-27 22:00"), color: "#f4cccc" },
  { title: "Joanna Koike", starts_at: Time.zone.parse("2027-07-27 22:00"), ends_at: Time.zone.parse("2027-07-27 23:00"), color: "#6fa8dc" },
  # Wednesday 28th July
  { title: "European Championship R4", starts_at: Time.zone.parse("2027-07-28 10:00"), ends_at: Time.zone.parse("2027-07-28 16:00"), color: "#d5a6bd" },
  { title: "Excursions", starts_at: Time.zone.parse("2027-07-28 10:00"), ends_at: Time.zone.parse("2027-07-28 20:00"), color: "#6fa8dc" },
  # Thursday 29th July
  { title: "Main Open R4", starts_at: Time.zone.parse("2027-07-29 10:00"), ends_at: Time.zone.parse("2027-07-29 14:30"), color: "#c9daf8" },
  { title: "European Championship R5", starts_at: Time.zone.parse("2027-07-29 10:00"), ends_at: Time.zone.parse("2027-07-29 16:00"), color: "#d5a6bd" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-07-29 12:00"), ends_at: Time.zone.parse("2027-07-29 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-29 13:30"), ends_at: Time.zone.parse("2027-07-29 14:30"), color: "#fff2cc" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-29 15:00"), ends_at: Time.zone.parse("2027-07-29 16:00"), color: "#fff2cc" },
  { title: "Rapid R4", starts_at: Time.zone.parse("2027-07-29 16:00"), ends_at: Time.zone.parse("2027-07-29 17:30"), color: "#00ffff" },
  { title: "Nations Cup R1", starts_at: Time.zone.parse("2027-07-29 18:00"), ends_at: Time.zone.parse("2027-07-29 19:30"), color: "#f4cccc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-07-29 18:00"), ends_at: Time.zone.parse("2027-07-29 20:30"), color: "#e06666" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-07-29 18:00"), ends_at: Time.zone.parse("2027-07-29 20:00"), color: "#b6d7a8" },
  { title: "Nations Cup R2", starts_at: Time.zone.parse("2027-07-29 20:30"), ends_at: Time.zone.parse("2027-07-29 22:00"), color: "#f4cccc" },
  # Friday 30th July
  { title: "Main Open R5", starts_at: Time.zone.parse("2027-07-30 10:00"), ends_at: Time.zone.parse("2027-07-30 14:30"), color: "#c9daf8" },
  { title: "European Championship R6", starts_at: Time.zone.parse("2027-07-30 10:00"), ends_at: Time.zone.parse("2027-07-30 16:00"), color: "#d5a6bd" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-07-30 12:00"), ends_at: Time.zone.parse("2027-07-30 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-30 13:30"), ends_at: Time.zone.parse("2027-07-30 14:30"), color: "#fff2cc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-07-30 15:00"), ends_at: Time.zone.parse("2027-07-30 17:30"), color: "#e06666" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-07-30 15:00"), ends_at: Time.zone.parse("2027-07-30 16:00"), color: "#fff2cc" },
  { title: "Rapid R5", starts_at: Time.zone.parse("2027-07-30 16:00"), ends_at: Time.zone.parse("2027-07-30 17:30"), color: "#00ffff" },
  { title: "Registration weekend Tmt", starts_at: Time.zone.parse("2027-07-30 18:00"), ends_at: Time.zone.parse("2027-07-30 22:00"), color: "#b7b7b7" },
  { title: "Nations Cup R3", starts_at: Time.zone.parse("2027-07-30 18:00"), ends_at: Time.zone.parse("2027-07-30 19:30"), color: "#f4cccc" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-07-30 18:00"), ends_at: Time.zone.parse("2027-07-30 20:00"), color: "#b6d7a8" },
  { title: "Nations Cup R4", starts_at: Time.zone.parse("2027-07-30 20:30"), ends_at: Time.zone.parse("2027-07-30 22:00"), color: "#f4cccc" },
  # Saturday 31st July
  { title: "Dutch dinner", starts_at: Time.zone.parse("2027-07-31 17:00"), ends_at: Time.zone.parse("2027-07-31 19:00"), color: "#6fa8dc" },
  { title: "Registration", starts_at: Time.zone.parse("2027-07-31 09:00"), ends_at: Time.zone.parse("2027-07-31 10:00"), color: "#b7b7b7" },
  { title: "European Championship Semi Finals", starts_at: Time.zone.parse("2027-07-31 10:00"), ends_at: Time.zone.parse("2027-07-31 16:00"), color: "#d5a6bd" },
  { title: "Magic The Gathering Tmt", starts_at: Time.zone.parse("2027-07-31 10:00"), ends_at: Time.zone.parse("2027-07-31 17:00"), color: "#6fa8dc" },
  { title: "Weekend Tmt R1", starts_at: Time.zone.parse("2027-07-31 10:30"), ends_at: Time.zone.parse("2027-07-31 13:30"), color: "#c9daf8" },
  { title: "Weekend Tmt R2", starts_at: Time.zone.parse("2027-07-31 14:30"), ends_at: Time.zone.parse("2027-07-31 17:30"), color: "#c9daf8" },
  { title: "Weekend Tmt R3", starts_at: Time.zone.parse("2027-07-31 19:00"), ends_at: Time.zone.parse("2027-07-31 22:00"), color: "#c9daf8" },
  # Sunday 1st August
  { title: "Photo", starts_at: Time.zone.parse("2027-08-01 13:30"), ends_at: Time.zone.parse("2027-08-01 14:00"), color: "#ffd966" },
  { title: "European Championship Finals", starts_at: Time.zone.parse("2027-08-01 10:00"), ends_at: Time.zone.parse("2027-08-01 16:00"), color: "#d5a6bd" },
  { title: "Weekend Tmt R4", starts_at: Time.zone.parse("2027-08-01 10:00"), ends_at: Time.zone.parse("2027-08-01 13:00"), color: "#c9daf8" },
  { title: "Weekend Tmt R5", starts_at: Time.zone.parse("2027-08-01 14:00"), ends_at: Time.zone.parse("2027-08-01 17:00"), color: "#c9daf8" },
  { title: "Reunion of Dutch Go Players", starts_at: Time.zone.parse("2027-08-01 16:00"), ends_at: Time.zone.parse("2027-08-01 22:30"), color: "#6fa8dc" },
  { title: "Registration 2nd week", starts_at: Time.zone.parse("2027-08-01 18:00"), ends_at: Time.zone.parse("2027-08-01 22:00"), color: "#b7b7b7" },
  { title: "Prizegiving", starts_at: Time.zone.parse("2027-08-01 18:00"), ends_at: Time.zone.parse("2027-08-01 19:00"), color: "#ffd966" },
  # Monday 2nd August
  { title: "Registration", starts_at: Time.zone.parse("2027-08-02 09:00"), ends_at: Time.zone.parse("2027-08-02 09:30"), color: "#b7b7b7" },
  { title: "Opening. SC Round 1-3", starts_at: Time.zone.parse("2027-08-02 10:00"), ends_at: Time.zone.parse("2027-08-02 17:30"), color: "#00ff00" },
  { title: "Main Open R6", starts_at: Time.zone.parse("2027-08-02 10:00"), ends_at: Time.zone.parse("2027-08-02 14:30"), color: "#c9daf8" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-08-02 12:00"), ends_at: Time.zone.parse("2027-08-02 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-02 13:30"), ends_at: Time.zone.parse("2027-08-02 14:30"), color: "#fff2cc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-08-02 15:00"), ends_at: Time.zone.parse("2027-08-02 17:30"), color: "#e06666" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-02 15:00"), ends_at: Time.zone.parse("2027-08-02 16:00"), color: "#fff2cc" },
  { title: "Rapid R6", starts_at: Time.zone.parse("2027-08-02 16:00"), ends_at: Time.zone.parse("2027-08-02 17:30"), color: "#00ffff" },
  { title: "Panda Team R1", starts_at: Time.zone.parse("2027-08-02 18:00"), ends_at: Time.zone.parse("2027-08-02 21:00"), color: "#ff00ff" },
  { title: "Women tmt R1", starts_at: Time.zone.parse("2027-08-02 18:00"), ends_at: Time.zone.parse("2027-08-02 19:30"), color: "#f4cccc" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-08-02 18:00"), ends_at: Time.zone.parse("2027-08-02 20:00"), color: "#b6d7a8" },
  { title: "GoDan 13x13 EC", starts_at: Time.zone.parse("2027-08-02 18:00"), ends_at: Time.zone.parse("2027-08-02 22:00"), color: "#f4cccc" },
  { title: "SC Welcome Party", starts_at: Time.zone.parse("2027-08-02 18:00"), ends_at: Time.zone.parse("2027-08-02 20:00"), color: "#00ff00" },
  { title: "Women tmt R2", starts_at: Time.zone.parse("2027-08-02 20:30"), ends_at: Time.zone.parse("2027-08-02 22:00"), color: "#f4cccc" },
  # Tuesday 3rd August
  { title: "Beer tasting", starts_at: Time.zone.parse("2027-08-03 20:00"), ends_at: Time.zone.parse("2027-08-03 22:00"), color: "#6fa8dc" },
  { title: "Main Open R7", starts_at: Time.zone.parse("2027-08-03 10:00"), ends_at: Time.zone.parse("2027-08-03 14:30"), color: "#c9daf8" },
  { title: "SC Round 4-6", starts_at: Time.zone.parse("2027-08-03 10:00"), ends_at: Time.zone.parse("2027-08-03 21:30"), color: "#00ff00" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-08-03 12:00"), ends_at: Time.zone.parse("2027-08-03 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-03 13:30"), ends_at: Time.zone.parse("2027-08-03 14:30"), color: "#fff2cc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-08-03 15:00"), ends_at: Time.zone.parse("2027-08-03 17:30"), color: "#e06666" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-03 15:00"), ends_at: Time.zone.parse("2027-08-03 16:00"), color: "#fff2cc" },
  { title: "Rapid R7", starts_at: Time.zone.parse("2027-08-03 16:00"), ends_at: Time.zone.parse("2027-08-03 17:30"), color: "#00ffff" },
  { title: "Panda Team R2", starts_at: Time.zone.parse("2027-08-03 18:00"), ends_at: Time.zone.parse("2027-08-03 21:00"), color: "#ff00ff" },
  { title: "Women tmt R3", starts_at: Time.zone.parse("2027-08-03 18:00"), ends_at: Time.zone.parse("2027-08-03 19:30"), color: "#f4cccc" },
  { title: "European 9x9 Championship", starts_at: Time.zone.parse("2027-08-03 18:00"), ends_at: Time.zone.parse("2027-08-03 22:00"), color: "#f4cccc" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-08-03 18:00"), ends_at: Time.zone.parse("2027-08-03 20:00"), color: "#b6d7a8" },
  { title: "Women tmt R4", starts_at: Time.zone.parse("2027-08-03 20:30"), ends_at: Time.zone.parse("2027-08-03 22:00"), color: "#f4cccc" },
  # Wednesday 4th August
  { title: "Karaoke night", starts_at: Time.zone.parse("2027-08-04 21:00"), ends_at: Time.zone.parse("2027-08-04 23:00"), color: "#6fa8dc" },
  { title: "Excursions", starts_at: Time.zone.parse("2027-08-04 10:00"), ends_at: Time.zone.parse("2027-08-04 20:00"), color: "#6fa8dc" },
  { title: "SC Finals, Lectures, Simultaneous", starts_at: Time.zone.parse("2027-08-04 10:00"), ends_at: Time.zone.parse("2027-08-04 21:30"), color: "#00ff00" },
  { title: "Panda Team R3", starts_at: Time.zone.parse("2027-08-04 18:00"), ends_at: Time.zone.parse("2027-08-04 21:00"), color: "#ff00ff" },
  { title: "Prizegiving", starts_at: Time.zone.parse("2027-08-04 21:00"), ends_at: Time.zone.parse("2027-08-04 22:00"), color: "#ffd966" },
  # Thursday 5th August
  { title: "Main Open R8", starts_at: Time.zone.parse("2027-08-05 10:00"), ends_at: Time.zone.parse("2027-08-05 14:30"), color: "#c9daf8" },
  { title: "SC Excursion to Amsterdam", starts_at: Time.zone.parse("2027-08-05 10:00"), ends_at: Time.zone.parse("2027-08-05 21:30"), color: "#00ff00" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-08-05 12:00"), ends_at: Time.zone.parse("2027-08-05 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-05 13:30"), ends_at: Time.zone.parse("2027-08-05 14:30"), color: "#fff2cc" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-05 15:00"), ends_at: Time.zone.parse("2027-08-05 16:00"), color: "#fff2cc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-08-05 18:00"), ends_at: Time.zone.parse("2027-08-05 22:00"), color: "#e06666" },
  { title: "Rapid R8", starts_at: Time.zone.parse("2027-08-05 15:00"), ends_at: Time.zone.parse("2027-08-05 16:30"), color: "#00ffff" },
  { title: "Pair go R1", starts_at: Time.zone.parse("2027-08-05 16:30"), ends_at: Time.zone.parse("2027-08-05 18:00"), color: "#f4cccc" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-08-05 18:00"), ends_at: Time.zone.parse("2027-08-05 20:00"), color: "#b6d7a8" },
  { title: "Pair go R2", starts_at: Time.zone.parse("2027-08-05 18:30"), ends_at: Time.zone.parse("2027-08-05 20:00"), color: "#f4cccc" },
  { title: "Pair go R3", starts_at: Time.zone.parse("2027-08-05 20:30"), ends_at: Time.zone.parse("2027-08-05 22:00"), color: "#f4cccc" },
  # Friday 6th August
  { title: "Main Open R9", starts_at: Time.zone.parse("2027-08-06 10:00"), ends_at: Time.zone.parse("2027-08-06 14:30"), color: "#c9daf8" },
  { title: "SC Farewell dinner", starts_at: Time.zone.parse("2027-08-06 18:00"), ends_at: Time.zone.parse("2027-08-06 20:00"), color: "#00ff00" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-08-06 12:00"), ends_at: Time.zone.parse("2027-08-06 17:30"), color: "#b6d7a8" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-06 13:30"), ends_at: Time.zone.parse("2027-08-06 14:30"), color: "#fff2cc" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-06 15:00"), ends_at: Time.zone.parse("2027-08-06 16:00"), color: "#fff2cc" },
  { title: "Rapid R9", starts_at: Time.zone.parse("2027-08-06 15:00"), ends_at: Time.zone.parse("2027-08-06 16:30"), color: "#00ffff" },
  { title: "Pair go R4", starts_at: Time.zone.parse("2027-08-06 16:30"), ends_at: Time.zone.parse("2027-08-06 18:00"), color: "#f4cccc" },
  { title: "Fun go*", starts_at: Time.zone.parse("2027-08-06 18:00"), ends_at: Time.zone.parse("2027-08-06 22:00"), color: "#e06666" },
  { title: "Simultaneous games", starts_at: Time.zone.parse("2027-08-06 18:00"), ends_at: Time.zone.parse("2027-08-06 20:00"), color: "#b6d7a8" },
  { title: "Pair go Semifinal", starts_at: Time.zone.parse("2027-08-06 18:30"), ends_at: Time.zone.parse("2027-08-06 20:00"), color: "#f4cccc" },
  { title: "Pair go Final", starts_at: Time.zone.parse("2027-08-06 20:30"), ends_at: Time.zone.parse("2027-08-06 22:00"), color: "#f4cccc" },
  # Saturday 7th August
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-07 13:30"), ends_at: Time.zone.parse("2027-08-07 14:30"), color: "#fff2cc" },
  { title: "Lecture", starts_at: Time.zone.parse("2027-08-07 15:00"), ends_at: Time.zone.parse("2027-08-07 16:00"), color: "#fff2cc" },
  { title: "Main Open R10", starts_at: Time.zone.parse("2027-08-07 10:00"), ends_at: Time.zone.parse("2027-08-07 14:30"), color: "#c9daf8" },
  { title: "SC Departure", starts_at: Time.zone.parse("2027-08-07 10:00"), ends_at: Time.zone.parse("2027-08-07 13:00"), color: "#00ff00" },
  { title: "Game reviews by professionals", starts_at: Time.zone.parse("2027-08-07 12:00"), ends_at: Time.zone.parse("2027-08-07 15:30"), color: "#b6d7a8" },
  { title: "Closing with Prizegiving", starts_at: Time.zone.parse("2027-08-07 16:00"), ends_at: Time.zone.parse("2027-08-07 18:00"), color: "#ffd966" }
]

event_group_seeds = [
  { key: "registration", name: "Registration", color: "#b7b7b7" },
  { key: "ceremony", name: "Ceremony and Official", color: "#ffd966" },
  { key: "main_open", name: "Main Open", color: "#c9daf8" },
  { key: "european_championship", name: "European Championship", color: "#d5a6bd" },
  { key: "rapid", name: "Rapid", color: "#00ffff" },
  { key: "senior", name: "Senior Tournament", color: "#f4cccc" },
  { key: "women", name: "Women Tournament", color: "#f4cccc" },
  { key: "team", name: "Team Tournament", color: "#f4cccc" },
  { key: "youth", name: "Youth Tournament", color: "#f4cccc" },
  { key: "pair_go", name: "Pair Go", color: "#f4cccc" },
  { key: "weekend", name: "Weekend Tournament", color: "#c9daf8" },
  { key: "other_side_tournaments", name: "Other Side Tournaments", color: "#f4cccc" },
  { key: "professional", name: "Professional Activities", color: "#b6d7a8" },
  { key: "lectures", name: "Lectures", color: "#fff2cc" },
  { key: "panda_team", name: "Panda Team", color: "#ff00ff" },
  { key: "fun_go", name: "Fun Go", color: "#e06666" },
  { key: "excursions", name: "Excursions", color: "#6fa8dc" },
  { key: "entertainment", name: "Entertainment", color: "#6fa8dc" },
  { key: "student_changqi", name: "Student Cup", color: "#00ff00" },
  { key: "other", name: "Other", color: CalendarEvent::DEFAULT_COLOR }
]

event_groups_by_key = event_group_seeds.each_with_object({}) do |event_group_data, memo|
  event_group = EventGroup.find_or_create_by(key: event_group_data[:key]) do |eg|
    eg.name = event_group_data[:name]
    eg.color = event_group_data[:color]
  end
  memo[event_group.key] = event_group
end

event_group_key_for = lambda do |title, color|
  normalized_title = title.to_s.downcase
  normalized_color = color.to_s.downcase

  case normalized_title
  when /\Apair go\b/
    "pair_go"
  when /\Ayouth tmt\b/
    "youth"
  when /\Awomen tmt\b/
    "women"
  when /\Asenior tmt\b/
    "senior"
  when /\Ateam tmt\b|\Anations cup\b/
    "team"
  when /\Aweekend tmt\b/
    "weekend"
  when /\Amain open\b/
    "main_open"
  when /\Aeuropean championship\b/
    "european_championship"
  when /\Arapid\b/
    "rapid"
  when /\Aregistration\b/
    "registration"
  when /\Aopening ceremony\b|\Avip dinner\b|\Aegf annual general meeting\b|\Aprizegiving\b|\Aclosing with prizegiving\b|\Aphoto\b/
    "ceremony"
  when /professional|\Asimultaneous games|game reviews/
    "professional"
  when /\Alecture\b/
    "lectures"
  when /\Apanda team\b/
    "panda_team"
  when /\Afun go\*/
    "fun_go"
  when /students|changqi|sc-cq|\Asc\b|\Aopening\. sc\b/
    "student_changqi"
  when /\Aexcursions\b/
    "excursions"
  when /\Apoker tmt\b|\Amagic the gathering tmt\b|\Ago conferences\b|\Ajoanna koike\b/
    "entertainment"
  when /\Ablitz\b|\Atsume go tmt\b|\Aeuropean 13x13 championship\b|\Aeuropean 9x9 championship\b/
    "other_side_tournaments"
  else
    case normalized_color
    when "#f4cccc"
      "other_side_tournaments"
    when "#6fa8dc"
      "entertainment"
    when "#00ff00"
      "student_changqi"
    else
      "other"
    end
  end
end

calendar_event_seeds.each do |calendar_event_data|
  explicit_color = calendar_event_data[:color]
  event_group_key = calendar_event_data[:event_group_key] || event_group_key_for.call(calendar_event_data[:title], explicit_color || CalendarEvent::DEFAULT_COLOR)
  event_group = event_groups_by_key.fetch(event_group_key)
  color_override = if explicit_color.present? && explicit_color.downcase != event_group.color.to_s.downcase
    explicit_color
  else
    nil
  end

  calendar_event = CalendarEvent.find_or_initialize_by(title: calendar_event_data[:title], starts_at: calendar_event_data[:starts_at])
  calendar_event.assign_attributes(
    ends_at: calendar_event_data[:ends_at],
    color: color_override,
    event_group: event_group,
    description: calendar_event_data[:description],
    location: calendar_event_data[:location]
  )
  calendar_event.save! if calendar_event.changed?
end

puts "✓ Seeded #{event_group_seeds.size} event groups"
puts "✓ Seeded #{calendar_event_seeds.size} calendar events"
