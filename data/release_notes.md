# v0.17.1b - Get to Know a Feed Before You Follow It, and a Podcast Wording Fix

- Each feed in Discover Feeds now has an info button in its corner that tells you about the feed: what it covers, a link to its site, how often it publishes, when it was last updated, and a few of its latest articles, so it's easier to get to know a feed before you follow it. Before, you had to know to click the feed's logo or name
- Fixed the compact sidebar calling podcast episodes "unread" when you point at My Library or a show. It now says "unplayed"
- When an article can't be shown in reader view and you get its webpage instead, a bar at the top now has an "Open in Browser" button. It helps with sites like the New York Times, whose pages can lock behind a sign-in or subscription and stop scrolling
- If a webpage crashes or uses too much memory, Paperboy now tells you and gives you a "Try Again" button, instead of leaving a page that doesn't respond

# v0.17.0b - Discover Feeds, a Compact Sidebar, and a Better Reader

- Discover Feeds, at the top of Feeds in the sidebar, helps you find new sites to follow. Browse feeds picked for Paperboy by subject, see news sites from around the world and in your own language, or search for a site or topic in the language you choose. Each feed shows how often it publishes, and you can look at its latest headlines before you follow it
- Not sure what to look for? Picture cards for topics like gaming, travel, space, and photography float around at the top of Discover Feeds. Point at one and it holds still while the others move out of its way, then click it to see feeds about that topic
- Find Podcasts is now called Discover Podcasts, to match Discover Feeds
- The sidebar can now shrink to a narrow strip of icons, leaving more room for your news. Use the sidebar button or F9 to switch, or choose Full or Compact under Sidebar in Preferences > App. Dots still show what's new, and each list has its own icon and name
- You can still hide the sidebar completely: right-click the sidebar button, choose "Hide Sidebar" from the main menu, or press Shift+F9
- Reader view now shows the full text of articles from more sites, and joins articles that are split over several pages
- The reader's "Previous Article" and "Next Article" buttons are now round arrows at its left and right edges. They stay out of sight while you read and appear when you move the pointer near an edge. Point at one and it opens out to show the article it leads to, with its picture, headline, source, and how old it is
- The reload button at the top of the window now reloads the article when you have one open in the reader, so the reader no longer has a reload button of its own
- Feeds that only call themselves "News" or "Politics" are now added with the site's name, such as "HuffPost – Politics". Feeds you already follow keep their names, and a name you type yourself is never changed
- Feeds you add by address or import from another app now get the site's own logo more often, instead of a generic icon
- Fixed the second of two feeds from the same site sometimes missing its logo when you added them close together
- Fixed articles showing without their pictures: those from The Guardian and Sports Illustrated, those about Google's Pixel phones, and any whose pictures were still loading when you reloaded the page, or left it and came back
- Fixed the New York Times sometimes blocking Paperboy as a bot. Paperboy now only loads a New York Times article's page when you open it, so some of its cards may not show a reading time or picture
- Fixed Discover Podcasts and your podcast library sometimes staying empty after the podcast server was too busy to answer
- Podcast lists and episodes are now saved, so they still show when you're offline or the server is busy, and your library's saved episodes show right away
- If podcasts can't load and nothing is saved yet, Paperboy now tells you why and gives you a "Try Again" button
- Paperboy now checks your shows for new episodes a little at a time when it starts, instead of all at once, so the podcast server is less likely to turn it away
- Everything new is translated into all twenty languages Paperboy supports, along with your podcast library, podcast categories, and other text that was still in English

# v0.16.2b - In-App Navigation: Back and Forward, and One Article After Another

- Back and Forward buttons beside the sidebar button take you to the pages you were on before, like in a web browser, and to the same spot you left on each one, showing the same articles without loading the page again. Alt+Left and Alt+Right, and your mouse's back and forward buttons, do the same. Going to a page from the sidebar still starts it at the top
- Swipe with two fingers on a touchpad, or in from the edge of a touchscreen, to go Back and Forward: the page slides off to uncover the one before, or the next one slides in over it, following your fingers. Swiping over a row that scrolls sideways still scrolls the row
- A page you go back or forward to comes back just as you left it: its cards don't fade in again, its pictures are there from the start, the loading spinner doesn't flash, and nothing moves once it's showing. You can scroll it the moment it appears. This works the same on every page, the Daily Brief, Podcasts, Your Library and Magazines included
- Only the pages near the one you're on are kept ready to come back instantly, so going back and forth a lot doesn't keep using more memory
- Switching pages from the sidebar no longer flashes the page you're leaving half changed
- The bounce at the top and bottom of a page, in the reader, and at the ends of sideways rows now follows your fingers when you pull past the edge with a touchpad and springs back smoothly, and a fast scroll carries a little past the edge in proportion to its speed. Pages no longer bounce when you switch between them
- "Previous Article" and "Next Article" buttons at the top of the reader take you through the articles on the page you opened it from, without going back to the page. Alt+Left and Alt+Right do the same, and so do your mouse's back and forward buttons, and the Left and Right arrow keys while you're reading
- When you close the reader after moving through articles, the page is scrolled to the last one you read
- The reader now always shows the article's text first. If it can't, it shows the article's webpage instead, so there's no reader view switch anymore, and "Open articles in reader view" is gone from Preferences
- Links on an article's webpage now open in your web browser
- Reader view now works for BBC News stories with a video, and for articles from Foreign Affairs, Fortune and Good e-Reader
- Articles split up by pictures, as on WIRED, Engadget and GQ, now show in full in reader view instead of stopping at the first picture, and a story's "Published" line no longer shows up as its first paragraph
- The podcast icon on a feed's Podcast button now matches the button's text once you're subscribed, instead of turning white and hard to see
- The check mark at the bottom of the Daily Brief no longer sometimes shows up as a missing icon

# v0.16.1b - Set Up the Daily Brief and Notifications When You First Start

- The welcome screens now include the Daily Brief: turn it on or off, pick when it's ready each day, and choose whether it shows the weather, markets, sports, and podcasts
- They also let you choose your notifications for breaking news, the Daily Brief, and new podcast episodes, set quiet hours, and keep Paperboy running in the background so notifications keep coming after you close the window
- Open the welcome screens again anytime from the main menu with "Show Welcome Tour"
- Saving an article now sends a small copy of its card, with the article's picture and title, flying over to Saved in the sidebar, where it lands with a ripple. If Saved is scrolled out of view in the sidebar, the card heads for the edge of the sidebar instead of flying off the top of the window
- Loading spinners are now softer, so they sit more quietly beside the loading text
- The new welcome screens are translated into all twenty languages Paperboy supports

# v0.16.0b - Daily Brief: The Day's News on One Page

- Paperboy is now in beta! From this version on, version numbers end in "b" instead of the "a" for alpha
- Added the Daily Brief, a short page that catches you up on the day. It leads with up to five top stories from the last 24 hours, followed by how the markets are doing, the latest sports results, and new episodes of your podcasts. Find it near the top of the sidebar
- The top stories are the biggest ones in your country's news, not picks based on what you read. When other outlets have the same story, choose "Also covered by" to see their headlines and open the one you'd like to read
- A new brief is put together once a day, at 7 in the morning unless you pick another time. It takes a few seconds, and the page tells you while it's on its way. Its stories stay the same all day, and you can still open it when you're offline
- A dot in the sidebar shows when there's a brief you haven't seen
- Turn on "Daily Brief" under Notifications in Preferences > App to be told when it's ready. If that falls in your quiet hours, the notification waits until they end. It's off by default
- Choose the time, and whether to show the weather, markets, sports, and podcasts, in Preferences > Personalization, or with the "Customize" button at the end of the brief
- If you don't want it, turn off "Enable Daily Brief" in the same place. Its page in the sidebar then shows how to turn it back on
- If you update your news manually, your brief is put together when you open it instead
- The tray menu now has "Today's brief"
- When you open a feed, articles that arrived since you last opened it are labeled "New". The label lasts until you read the article or leave the feed
- The "New" labels on feeds and podcasts now have the same rounded shape as the outlet labels on article cards
- Fixed the loading spinner freezing on every page after the first one
- Switching between pages is smoother: several things that briefly froze Paperboy while a page loaded now happen in the background
- Fixed Paperboy closing when it showed certain pictures, such as some podcast covers
- Right-click menus throughout the app now look like the main menu
- The Daily Brief is translated into all twenty languages Paperboy supports, along with text from the last two versions that was still in English, such as category notifications and "Mark all as played"

# v0.15.4a - Clearer Podcast Dots and Episode Counts, and a Notification Dot in the Tray

- The dot and the "New" labels on podcasts now only show for episodes that just came out: anything from the last 24 hours, and a show's latest episode for up to 30 days. Older episodes no longer pile up as new
- When you subscribe to a podcast, it gets a dot right away for its latest episode, unless the show has been quiet for over 30 days. Before, nothing counted as new until another episode came out
- The number next to a podcast now counts every episode you haven't played, including ones from before you subscribed
- Looking through a podcast's episodes never clears its dot or its number. Playing its new episodes clears the dot, and the number goes down with each one you play. To clear both at once, choose "Mark all as played" from its right-click menu
- After updating, some of your podcasts may show a dot or a higher number, because episodes you opened but never played in older versions now count again
- Fixed the "New" label not appearing on a podcast's episode until you reopened it after subscribing
- The tray icon now shows a dot when Paperboy has sent a notification since you last opened it. The dot goes away when you open Paperboy, not when you clear the notification

# v0.15.3a - Category Notifications, and New Article Dots for Feeds and Categories

- Feeds in the sidebar now show a dot on their logo when new articles have arrived since you last opened them, just like podcasts do. When the Feeds section is collapsed, the dot appears next to its title instead
- The dot goes away when you open the feed, mark it as read, or read its new articles somewhere else, such as My Feed
- Categories can now notify you about new articles from the built-in sources. Right-click a category in the sidebar and choose "Notify me", or turn them on in Preferences > App > Notifications. You get one notification per category until you open it, so busy ones don't keep interrupting you. Each one shows the category's icon from the sidebar
- Categories in the sidebar now get the same dot when there's something new since you last opened them
- Paperboy now checks your categories in the background on your update interval, so their unread counts stay current. Fox News isn't included in these checks yet, but still appears when you open a category
- Fixed opening a podcast clearing its dot even if you hadn't listened to its new episodes. Episodes now stay new until you play them, and the count goes down as you do
- Added "Mark all as played" to a podcast's right-click menu, for when you want to skip the rest
- Podcasts now list more of their past episodes
- Subscribing to a podcast no longer counts its older episodes as new
- Fixed notifications showing a "missing" icon when a feed has no logo or a podcast has no cover art. They now show Paperboy's icon instead
- Fixed refreshing the news or pausing a podcast from the tray icon's menu bringing up Paperboy's window when it was minimized
- Screen readers can now announce the dots in the sidebar

# v0.15.2a - Choose What Notifies You, Faster Feed Notifications, Fixes for Generated Feeds, and Optimized Builds

- RSS feeds you've turned notifications on for are now checked about every 15 minutes, even if your update interval is longer. Feeds that Paperboy generates itself still follow your update interval, and are checked at most once an hour
- Added a "Feeds and podcasts" page under Notifications in Preferences > App. See which of your feeds and podcasts notify you, and turn each one on or off
- Fixed feeds generated from a website leaving out many of its main stories, on sites that keep their articles under "/news"
- Fixed generated feeds sometimes failing to update because one article page didn't respond, or because the site was still loading
- Generated feeds with nothing new are no longer counted as updated, and quiet ones are checked less often
- Paperboy is now released as an optimized release build instead of a debug build, so you may notice it running faster

# v0.15.1a - Notification Fix for the AppImage, and Notification Icons

- Fixed notifications never appearing on GNOME when running Paperboy as an AppImage
- Notifications now show where they came from: the feed's logo, the podcast's cover art, or the logo of the outlet reporting breaking news
- Fixed many pictures, including most podcast covers, being downloaded again every time Paperboy started, even though they were already saved

# v0.15.0a - Notifications, Breaking News, and Running in the Background

- Paperboy can now show desktop notifications while you're using another window. Clicking one opens the article, feed, or podcast it's about
- New episodes of podcasts you subscribe to notify you by default. Right-click a show in the sidebar to mute it
- RSS feeds only notify you if you ask them to: right-click a feed in the sidebar and choose "Notify me". Several new articles from one feed arrive as a single notification
- Added breaking news notifications, for when several major outlets report the same story. You get at most three a day, and they're off until you turn them on in Preferences > App
- Added quiet hours, when anything new only shows in the sidebar
- Added "Keep running in the background" in Preferences > App. Closing the window then leaves Paperboy checking for news and playing your podcast, until you choose Quit. It's off by default
- With background running turned on, Paperboy has its own icon in the system tray, where your desktop supports one. Its menu shows unread headlines and lets you pause your podcast, refresh the news, reopen the window, or quit
- All of the new settings and menus are translated into the twenty languages Paperboy supports

# v0.14.2a - Fixes for Atom and RSS 1.0 Feeds, Sharper Hero Images, and Recommendations

- Articles from WordPress sites that publish Atom feeds now open the article itself, instead of its comments feed
- Feeds in the older RSS 1.0 format now show their articles, instead of appearing empty
- Podcast episodes in your feeds no longer have their audio file downloaded as if it were the article's picture, which used a lot of data and memory for nothing
- Articles in feeds that give their date in a less common format now show when they were published, and sort correctly in Local News
- Large hero pictures stay sharp, instead of sometimes being swapped for a smaller, softer copy a moment after the page loads
- Pictures on cards that start out of view now always load once they come into view
- Disliking an article in "Recommended for you" no longer sometimes makes another article disappear from its category row
- Articles you've already read now show as read on the large featured cards even when they have no picture
- Fixed a possible crash when placing the first featured article on a page
- A Front Page row's arrow no longer offers more articles after switching away and back when there are none left to load
- Paperboy no longer writes to its debug log every time it shows a featured article

# v0.14.1a - My Library for Your Podcasts, Recommendations From Your First Article, and a Feed Freeze Fix

- "Recommended for you" now appears on the Front Page as soon as you open or give a thumbs up to your first article, instead of after ten. It always fills with the articles that best match what you read and like, starting broad and getting more personal the more you read and rate
- Fixed Paperboy freezing while loading a feed whose articles contain certain malformed character codes
- Article cards appear faster, especially on busy pages or when you have many saved articles
- Feeds and article images are processed faster
- Preferences opens faster and no longer lags while opening, especially when you follow many feeds or have a large article cache. Your feed lists in Preferences also open without a pause, with each feed's logo appearing as it loads
- Fixed memory that kept growing while browsing podcasts, the Magazine Rack, and sports scores, and each time a right-click menu was opened, a link or video opened in its own page, or an article was saved
- Paperboy now logs an error when it can't save which articles you've read, or can't back up a damaged settings file, instead of failing silently
- The icon on onboarding's "Where Are You Reading From?" page is now the same soft grey as the large icons on the other pages, instead of solid black or white
- In reader view, right-clicking selected text now offers "Search Google for …", which opens a Google search for it in your browser
- Right-clicking a single selected word in reader view also offers "Define …", which shows its definition in a small popup right under the word, with its pronunciation and meanings grouped by noun, verb, and so on. Definitions come from Wiktionary through the Free Dictionary API, and are in English
- The add-note button in reader view, and the right-click menus in the sidebar and on article and podcast cards, now have a deeper shadow, so they stand out from what's behind them
- Fixed podcast cover art sometimes missing from the player bar and your desktop's media controls after reopening Paperboy in the middle of an episode. If the cover hasn't finished downloading when the episode loads, it now appears as soon as it arrives, and the media controls no longer show the previous episode's cover after you switch
- Added My Library, a new page for the podcasts you subscribe to, under Podcasts in the sidebar. Its badge counts the new episodes across all your shows
- My Library opens with Up Next: up to four episodes to listen to next, starting with ones you're partway through, then the newest unplayed episode from each show. Each card shows when the episode came out, a "New" tag for episodes released since you last opened the show, and a play button with the time left, such as "42m". Once you start an episode, a small progress bar slides out next to the time. Clicking a card plays it, and right-clicking it offers more info or removing the show
- Below Up Next, Your Shows lists every show you subscribe to as a grid of cover art, most recently updated first. Each card shows who makes the show, when it last had a new episode, and how many new episodes you haven't heard
- Searching on the My Library page searches your own shows by name, publisher, or category
- Your subscribed shows now appear in their own "Shows" list in the sidebar, which you can collapse, and each one shows its cover art instead of a generic microphone icon
- Sidebar icons now line up in a single column. Category icons sat slightly left of feed logos and podcast cover art, and the "+" on "Add RSS Feed" and "Add a Podcast" was off-center
- Fixed podcast cover art in the sidebar sometimes not appearing at startup, especially when an episode was loaded in the player

# v0.14.0a - Paperboy Goes International: Your Country's News, a Per-Country Front Page, and Translations in Twenty Languages

- Paperboy now works outside the US. A new Country setting (Preferences → Personalization → Region) picks which country your news comes from, out of the 87 country and language editions Google News offers. It's searchable, and set to "Automatic" by default, which picks your country from your system's time zone and language
- Onboarding has a new "Where Are You Reading From?" page, second in the tour, so you can check the country Paperboy picked and change it before you start
- Outside the US, the "US News" category becomes your country's national news, such as "Brazil News", with headlines from Google News. Articles show the outlet that actually published them
- The national news category's icon is your country's flag, with versions for light and dark mode. Header icons are a little larger so the flags fit
- Outside the US, the Front Page and Trending now show your country's news. The Front Page leads with national headlines, followed by World, Business, Technology, Science, Health, Sports, and Entertainment, and Trending shows Google News' top stories for your country. Each country's Front Page is cached separately, so switching countries doesn't show the previous one's articles
- Outside the US, each category also shows your country's Google News section for it, in your language: World News, Business, Technology, Science, Health, Sports, and Entertainment. Politics and Lifestyle have no Google News section and are unchanged
- NPR, WSJ, the New York Times, and Bloomberg return a full set of articles whichever country you pick. Their searches always use Google News' US edition, since other countries' editions return few or none of their stories. Thanks to djairjr for the fix
- Local News now asks for a postal code instead of a ZIP code, with examples from outside the US, and postal code lookups prefer results in your country
- Place names that already have mixed casing are kept as written, such as "Rio de Janeiro", and two-letter town names are no longer capitalized as if they were US states
- Added translation support, and a Portuguese (Brazil) translation covering the whole interface, including menus, Preferences, onboarding, the reader, podcasts, magazines, notes, and weather conditions. Thanks to djairjr for the translation
- Paperboy is now translated into Spanish, French, German, Italian, Russian, Japanese, and Simplified Chinese, covering the whole interface. One Spanish, French, or German translation serves every country that speaks it, such as Mexico and Argentina, Canada and Belgium, or Austria and Switzerland
- Added Portuguese (Portugal), Dutch, Polish, Turkish, Korean, Ukrainian, Traditional Chinese (for Taiwan and Hong Kong), Indonesian, Vietnamese, Arabic, and Hebrew translations, covering the whole interface. Before, Paperboy was in English in Portugal, since the Brazilian translation isn't used there
- In Arabic and Hebrew, the arrow buttons on scrolling rows, the hero carousel, and the magazine reader stay on the side their arrow points to, and light up on the side your pointer is on. Scrolling titles in right-to-left scripts, such as an Arabic podcast name in the player bar, now start from the right and scroll the right way
- Paperboy's name, description, and search keywords in your app launcher and software center are now translated, so searching for words like "Nachrichten" or "notícias" finds it
- The AppImage now includes the translations, so it shows the interface in your language like the other builds do
- Country names in the Country setting are now shown in your language, and sorted alphabetically in it
- The national news category's name, such as "Brazil News", and Local News headers, such as "Dallas News", are now translated, along with "Automatic" in the Country setting and the category names in page headers
- Fixed some interface text never being offered for translation, including the Front Page and Trending headers and several loading and error messages
- Article times and dates now follow your language, both in wording and in date order: the "7m ago" on article cards, the date on cards older than a week, the date in page headers, article bylines, and game days on sports score cards. In German, for example, they read "vor 3 Std." and "5. Okt."
- Notifications, buttons, and dialogs that were still in English are now translated, including the messages when you follow a source, add a feed or podcast, go offline, or rate an article; the reading time on article cards; the built-in outlets' descriptions in Preferences; the Clear Cache and Reset confirmations; the "Go to" buttons in My Feed; and the subject and message of articles shared by email
- Counts now use the right plural in every language, including ones with more than one plural form such as Russian, for example in search results, saved articles, followed feeds, podcasts and their episodes, magazines, sources, categories, locations, and import messages. Search results are now translated as whole sentences, so they read naturally instead of having the word "articles", "podcasts", or "magazines" dropped into them
- Cache sizes in Preferences → App → Data now use your language's units and decimal separator, such as "2,5 MB" in German or "2,5 Mo" in French, and the RSS feed cache's article count uses the right plural
- Market index cards now format prices and changes with your locale's decimal separator and digit grouping, such as "51.234,50 $" in German, with the dollar sign where your language puts it. Prices are still in US dollars. The time shown when you hover over a chart now follows your 12-hour or 24-hour clock setting
- Translated the remaining English text, including the weather header's high and low, the follow button's tooltip on article cards, the messages when a podcast or magazine is added, the time left on podcast episodes, "By" in reader view bylines, magazine download errors, the confirmation when you remove a magazine source, and fallback names such as "Local News", "No title", and "Unknown". Messages that used to be built from pieces, such as "Podcast added: …", are now translated as whole sentences
- Article bylines now follow your system's 12-hour or 24-hour clock setting
- Fixed a failed feed showing a loading spinner until it timed out, instead of an error message, when Paperboy is in a language other than English
- Fixed dates on article cards older than a week sometimes being a day off, since they didn't use your time zone
- Fixed the page header's date padding the day with a zero, such as "October 05"
- Added a Contributors page to the About dialog, listing each contributor and what they contributed
- Websites are asked for pages in your language
- Fixed articles from pages that aren't in UTF-8, such as Chinese (GB2312) or Latin-1 pages, failing to open in reader view
- Fixed the Front Page's hero carousel sometimes not appearing after picking a new country, until you refreshed
- Sports score cards now cover individual sports: tennis (ATP and WTA), golf (PGA Tour, LPGA Tour, and DP World Tour), racing (Formula 1, NASCAR Cup Series, and IndyCar), and PFL. They're off by default; switch them on in Preferences → Personalization → Sports Score Cards → Leagues
- Golf and racing cards show the top three places, with each athlete's flag, and golfers level on score share a place, such as "T2". Tennis cards show the games won in each set
- Tennis, golf, and racing cards now show the name of the tournament or race, along with the round or session, such as the semifinal of the China Open or qualifying for the Bahrain Grand Prix
- Tennis shows main-draw singles matches from about the last day to the next day and a half, so a tournament's earlier rounds don't flood the row. Formula 1 shows qualifying and races, not practice sessions
- Golf tournaments that haven't started show their date instead of "TBD", and no longer show the day before in time zones west of US Eastern
- Added 16 regional football (soccer) and rugby leagues: La Liga, Bundesliga, Serie A, Ligue 1, Eredivisie, Primeira Liga, Süper Lig, the Europa League, Liga MX, the Brasileirão, Argentina's Liga Profesional, the Copa Libertadores, the J.League, the Saudi Pro League, the A-League, and the Six Nations. Each one is on by default in the countries that follow it, such as La Liga in Spain, the Bundesliga in Germany, Austria, and Switzerland, or Liga MX in Mexico and the US Spanish edition, and its section comes first in the Sports category there unless you've set your own section order. Everywhere else they're off until you switch them on
- Preferences → Personalization → Sports Score Cards has two new pages. Leagues lists every league under a region heading (International, Europe, United States and Canada, Latin America, and Asia and Oceania), with its sport underneath, so you can switch each one on or off. Section Order lets you drag the leagues that are on into the order their sections appear in the Sports category
- NFL, NBA, MLB, NHL, and MLS score cards are now on by default only in the US and Canada, and college leagues only in the US. Elsewhere they're off until you switch them on in Preferences → Personalization → Sports Score Cards → Leagues. If you already switched a league on or off yourself, your choice is kept
- Onboarding's Live Sports Scores page now groups leagues by region, with each league's sport underneath, the same as Preferences' Leagues page. Drag-to-reorder moved out of onboarding; set the order of league sections anytime in Preferences → Section Order
- Fixed Trending sometimes showing fewer than 10 articles when it first loads, with the rest appearing later

# v0.13.1a - Sidebar Footer with Notes and Now Playing

- Added a fixed footer to the bottom of the sidebar with Notes and a new Now Playing button, so they're always in reach without scrolling the list
- Notes moved from the sidebar list into the new footer
- Now Playing shows or hides the podcast controls without stopping playback. It's highlighted while the controls are open, and grayed out when nothing is loaded
- Now Playing shows animated bars while a podcast is playing, lined up with the sidebar's unread counts
- Added a minimize button next to the podcast controls' close button, so you can tuck them away without stopping playback. The close button's tooltip now says "Stop and close" to make the difference clear
- The podcast controls now stay hidden when the next episode starts on its own, instead of popping back up
- New Now Playing icon, with a white version for dark mode
- Sidebar icons and unread counts now sit closer to the edges of the sidebar, giving names a little more room
- Fixed the podcast controls showing 0:00 after reopening the app, even though the episode resumes where you left off. They now show your saved spot right away

# v0.13.0a - Categories First, Sources as Filters, and a New Categories Page

- Categories are now the main way to browse news. They're filled from the Paperboy service alongside your enabled sources, so a category never comes up empty or sends you back to the Front Page just because none of your sources cover it
- Turning a source off now works as a filter: its articles are hidden everywhere except Saved, History, and your own RSS feeds
- Added a Categories page to Preferences where you can switch categories on or off and drag them into the order you want. The same list drives the sidebar and My Feed, and all ten categories are on by default
- Renamed the sidebar's "Popular Categories" section to "Categories" and added a "Manage Categories" row to it
- Changes to categories and My Feed now apply right away, without the refresh prompt
- Onboarding has a new "What Do You Want to Read?" page, clearer wording on the sources page, and no longer shows the outdated "No Sources Enabled" warning
- There's no longer a single "default source," so Paperboy no longer falls back to The Guardian
- Removed the Markets, Industries, and Economics categories, which only Bloomberg provided
- Sources without a feed for a category now show nothing there instead of filling it with world news
- Added NPR's Business feed
- Turning off all your sources is now remembered instead of bringing the defaults back
- Confirmation prompts now look the same throughout the app, and icons in Preferences are a consistent size
- Fixed PBS being ignored when you turned it on or used it as your only source
- Fixed ABC News and WSJ articles being filed under Science, and NPR articles under Business, by mistake
- Fixed outlets with similar names getting another outlet's name and logo, such as TIME showing as the New York Times or Fox Sports as Fox News
- Fixed settings failing to load properly on first launch
- Fixed crashes when saving some settings and opening some dropdown menus
- Fixed empty spots in the Front Page's Trending grid when some trending stories came from sources you've turned off, and Trending repeating stories already shown in the hero carousel
- Fixed the follow button sliding under the thumbs up/down buttons on narrow Front Page cards, such as Trending, when the source has a long name. The name is now shortened to make room
- The thumbs up/down buttons on Front Page cards are now the same height as the source badge beside them
- Fixed a typo on the My Feed page when My Feed is turned off

# v0.12.5a - Recommended For You, and Podcast Playback Order Fixes

- Added a personalized "Recommended for you" panel to the Front Page, based on the topics, sites, and categories you read most. It appears once you have some reading history
- Added thumbs up/down on Front Page cards — disliking an article fades it out and swaps in the next best pick; liking or disliking shapes future picks more than reading history alone
- Recommendations now rotate instead of repeating the same picks, and lean slightly toward newer articles
- Added a "Show recommendations" toggle under Personalization > Front Page to turn the section off entirely
- Fixed sports articles landing in "More Stories" instead of the Sports row
- Fixed the "More Stories" arrow never loading more articles
- Front Page rows now show a tidier number of articles sized to each row instead of a flat cutoff
- Fixed next/previous playing podcast episodes out of order — they now go by release date, so a show plays start to finish correctly
- Next/previous grey out at the start/end of a show's episodes and always follow whichever show is actually playing
- Your current show's episode list now works right after restarting the app, even offline
- Fixed a doubled-up line in the podcast episode list
- Fixed long source names pushing the article preview pane sideways

# v0.12.4a - ABC News Video, Article Link, and Follow Button Fixes

- Fixed every ABC News article without its own video playing the same generic "Headlines from ABC News Live" clip. Those articles (including all AP wire stories) now show no video, and ABC stories with their own clip play that clip
- Fixed articles whose links rely on a query string (such as ABC News's story?id= pages) opening to a "page unavailable" error. Articles now open, and are saved to History, with their full link
- The follow button on article cards now appears only on the Front Page and in search results, where you're likely to find sources you don't follow yet
- Search results now show a source badge on every article, including ones from your followed feeds, with the same follow button on hover
- Built-in sources now get the follow button too: a check shows when the source is enabled, and following a disabled one switches it back on. The card's right-click menu offers "Enable built-in source" for disabled ones
- Fixed cards showing a source as followed because of a different feed on the same site (for example, following Yahoo Finance marked every Yahoo article as followed)
- Fixed articles from other sites being treated as built-in sources when their link merely mentioned one (such as "bloomberg" in the article's address)
- Redesigned the checkmark used throughout the app (following, subscribed podcasts, magazine selection, and onboarding) as a smaller, cleaner check inside a white-ringed circle, drawn the same way regardless of your icon theme
- Onboarding's theme and source checkmarks now use your GNOME accent color instead of a fixed green
- Fixed the local weather staying in the header after starting a search from Local News or My Feed

# v0.12.3a - Fixes for Background Article Audio, Stalled Page Loads, and a Front Page Freeze

- Fixed articles opened in reader view still loading the full page in the background, which on sites like ABC News played the lead video behind the reader and kept its audio going after the video dialog closed. The web page now loads only when you switch to it, and opening another article clears out the previous page
- "Save for later" in reader view now uses the article's actual title
- Fixed articles and feeds from some sites (such as Cosmopolitan, Elle, Esquire, and Road & Track) hanging for up to 30 seconds before loading, due to an HTTP/2 bug in libsoup. These requests now switch to HTTP/1.1 right away
- Fixed the app freezing on the Front Page for up to 20 seconds, sometimes bringing up GNOME's "not responding" prompt, while the Paperboy backend was starting up

# v0.12.2a - Follow Sources From Cards, Local News Menu, and Video Fixes

- Added a follow button that slides out of the source badge when you hover an article card, the hero card, or hero carousel slides. Sites you already follow show an accent checkmark, and built-in sources don't get the button
- Moved the reader view and preview buttons from the center of the card image to a small pill in the image's top-right corner
- Added a right-click menu to Local News cities in the sidebar with "Change location" and "Remove location"
- Category labels on article cards now use your GNOME accent color instead of a fixed blue, and stay readable in light and dark mode
- Fixed Brightcove videos (such as Al Jazeera's) stopping after about 10 seconds

# v0.12.1a - Sports Highlights & In-App Video, Reading Times, Local Weather, and MPRIS

- Added a Highlights row to the Sports page with up to 12 ESPN video clips from your enabled leagues. Clips of your favorite teams come first, and the row refreshes every 30 minutes while Sports is open
- Added in-app video playback across news sites: reader view now finds an article's lead video using the standard tags most publishers include, and plays it in a new video player dialog with autoplay and fullscreen
- The video player handles publisher players, YouTube, Vimeo, Dailymotion, and MP4/HLS streams (via bundled hls.js), with site-specific tweaks for ESPN, Fox News, Fox Business, ABC News, and PBS
- Video-only pages now open in reader view as a title and video instead of failing, and the reader no longer shows a duplicate hero image when the video already uses it as its poster
- Added "N min read" to article, hero, and history cards, using the site's own reading time when it publishes one. For feeds that only include an excerpt, the article is fetched in the background to get it
- Added current weather and today's high/low for your local area to the Local News header and My Feed (via Open-Meteo, in °F or °C to match your locale); clicking it opens GNOME Weather if installed
- Added MPRIS support so podcast playback shows up in GNOME media controls and on the lock screen, and responds to media keys
- Added a dedicated search to Magazine Rack that filters your library by title, category, or source
- The Saved page header now shows your saved article count instead of the date, and History hides the date row and moves "Clear History" up next to the title
- The header date now stays correct past midnight
- The image viewer and video player now center over the content area, with the sidebar dimmed along with it
- Fixed Local News articles appearing out of order: they now show newest-first, cached and live results are merged without duplicates, and newer stories are no longer cut by the item cap
- Fixed favorite-team scores not showing, and game start times failing to parse (which also broke score polling and My Feed's game filter)
- Game times now follow your time zone and GNOME clock format, finished games show their date, unscheduled games show "TBD", and postponed or canceled games no longer show 0-0
- Scores rows are now sorted by start time and open on the first live game (or the latest result), include upcoming soccer fixtures and the next day's games, and My Teams is trimmed to the last 5 results and next 5 games
- Fixed a full-page error staying over loaded articles when just one source failed on Sports, multi-source categories, or My Feed
- Fixed dark logos with transparent backgrounds disappearing on dark themes by giving circular source logos a light backing

# v0.12.0a - Magazine Rack & PDF Reader, Reading History, My Feed Extras, and a Feed Refresh Overhaul

- Added Magazine Rack to import, organize, and read PDF magazines with two-page spreads, pinch/button zoom, swipe page turning with live drag-peek, and a slide-out table of contents panel
- Added an "Organize Rack" drag-and-drop dialog to sort magazines into custom categories, reorder category rows, and toggle flat-grid or category-row views
- Added multi-select to Magazine Rack (right-click "Select", Ctrl+click, or Ctrl+A) with a bottom action bar for batch deletion
- Magazines now reopen at the page you left off on
- Integrated a sandboxed PDF thumbnailer subprocess running via internal re-exec (--internal-magazine-thumbnailer) with crash containment and prefetch caching
- Added a dedicated History view displaying previously read articles in a compact horizontal card layout with relative viewed timestamps, search, and a "Clear History" confirmation dialog
- Added centered empty states for History, Saved, and Magazines, replacing the false "No articles could be loaded" error
- Updated article card styling to display category names as colored accent text above the title instead of floating badges
- Added customizable preview rows at the top of My Feed for Sports scores, Markets, Podcasts, and Magazines with quick "Go to" buttons
- Personalized the My Feed sports row: it follows your league order and favorite teams, puts favorites and live games first, and skips leagues in their off-season
- Fixed the My Feed unread badge resetting on restart, and made disabling My Feed fully clear its content, extras rows, and badge
- Added support for up to 5 Local News cities, each with its own expandable sidebar row and unread count, plus a Preferences group to reorder, change, add, and remove them
- Replaced geocode-glib with direct Nominatim lookups for more accurate town, ZIP, and nearby-metro (within 200 km) results, and removed the dependency
- Improved Local News articles to show the real publisher name, logo, and source badge, and to strip the " - Publisher" suffix from titles
- Fixed the Local News reader view and thumbnails by decoding Google News redirect links, and stopped Google's logo from being used as article thumbnails
- Added renaming for followed feeds from the sidebar right-click menu or Preferences > Feeds
- Added new-episode dots to podcast shows in the sidebar (and to collapsed Podcasts and Popular sections), plus a "More info" item in the podcast right-click menu
- Split the Preferences Sources tab into Built-in sources and Custom feeds subpages, and added Podcasts and Magazines groups to manage subscribed shows and magazine sources
- Added pinch-to-zoom, zoom buttons, and click-and-drag panning to the image viewer
- Reworked background feed refresh into a per-feed scheduler with adaptive intervals, exponential backoff on failures, and pausing while the window is hidden (slower on metered connections and power-saver mode)
- Added conditional GET (ETag/Last-Modified) caching for RSS feeds, so unchanged feeds are served from disk
- Added a memory watchdog that kills runaway WebKit pages over 1.5 GB, and capped merged generated feeds at 100 items
- Improved publish-date extraction for generated feeds and fixed blank card times on sites like AP News; outdated generated feeds now regenerate automatically and are no longer lost if a rewrite fails
- The Guardian now loads through the Paperboy backend after its public API key stopped working, and Guardian and Fox articles now appear in search
- Removed Reddit as a built-in news source (Share to Reddit and user-added Reddit RSS feeds still work)
- Fixed feeds stalling on some HTTP/2 servers by falling back to HTTP/1.1, fixed request timeouts getting stuck at 8s, and silenced parser noise from slightly malformed feeds
- Each view now owns its requests, timers, and on-screen messages, and cleans them all up on exit, so articles, loading spinners, "No more articles", and load-more buttons no longer leak into the next view
- Unified page container ownership and cleanup logic, preventing lingering widgets across page switches, and reset scroll position when navigating categories
- Search now uses its own standard grid layout instead of inheriting the Front Page layout
- Fixed several memory leaks that kept cards, sections, and animations alive after leaving a page
- Fixed Sports and Markets rows going empty after switching pages
- Fixed the article extractor discarding real article bodies on some WordPress sites, and bundled readability.js in the AppImage so the rendered-page fallback works
- Fixed the first-run landing page to open Front Page, and made factory resets save properly
- Fixed a UI deadlock from overlapping feed generation requests, and "WebProcess didn't exit" aborts when quitting mid-render
- Fixed oversized and blurry source badge logos on fractional-scale and HiDPI displays
- Fixed sidebar sections not remembering their expanded state, the expander caret over-rotating, and lists jumping after closing a dialog
- Consolidated redundant symbolic icon size tiers into a single resolution-independent icon directory
- Reorganized the source tree into feature subfolders

# v0.11.3a - Hotfix: Image Viewer Memory Leak

- Fixed a memory leak when closing the full-size image viewer dialog
- Removed a redundant duplicate banner image copy from the AppImage build

# v0.11.2a - Hotfix: Fix Missing Resources Needed for About Dialog

- Fixed missing resources (banner image and release notes) needed for the about dialog

# v0.11.1a - Backup & Restore, WebKit Extraction Rewrite, and a Stability Pass

- Fixed a reader-view crash when adding a note, plus added numbered badges linking note markers to their cards
- Added factory reset and full backup/restore (OPML for feeds/podcasts, JSON for notes) in Preferences
- Replaced the html2rss extraction backend with WebKit-based JavaScript extraction for JS-rendered pages
- Reworked sports score cards to update in place instead of rebuilding each poll, fixing a GTK4 leak, and added a league badge carousel and My Teams row
- Reader images can now pop out into a full-bleed viewer dialog
- Fixed a FeedUpdateManager deadlock, a WebKitGTK crash on regeneration timeouts, and several Front Page/My Feed reveal-timing glitches

# v0.11.0a - Market Index Cards, Article Notes, Gestures & Thumbnail Backfill

- Added market index cards with live intraday price charts for major indices and BTC, plus a hover readout showing price/time at any point
- Added per-article notes with rich-text editing (bold, italic, highlights, lists) and a dedicated Notes sidebar listing every note
- Added automatic thumbnail backfill so articles missing a real image get one extracted in the background
- Replaced the reader's hand-rolled swipe-to-close gesture with a native libadwaita navigation gesture
- Fixed reader view scroll/selection glitches, blurry HiDPI sidebar icons, and malformed author/date extraction on some sites

# v0.10.1a - Hotfix: Reader View Memory Leak

- Fixed WebKit reader web processes never terminating, leaking a sandboxed process every time reader view was used

# v0.10.0a - In-App Reader View & Native Article Comments

- Added a distraction-free reader view with title/byline/hero image/body extraction, video and embed support, and customizable text size, font, and color scheme
- Added native article comments pulled from RSS, Disqus, Hacker News, and three reverse-engineered comment platforms (Coral, OpenWeb, Viafoura), shown in a slide-in comments pane
- Added hover quick-action buttons on article cards to jump straight into reader view
- Added podcast discovery for followed RSS feeds, letting you find and subscribe to a site's podcast directly from its feed
- Fixed podcast mini-player cover art missing after app restart, and several Saved Articles/reader hero image and theming glitches

# v0.9.0a - Podcasts, Global Search & Memory Fixes

- Added a full podcast experience: discovery with hero cards and category rows, GStreamer playback with a persistent mini-player, SQLite-backed subscriptions, and played/new episode tracking
- Replaced category-scoped search with a fuzzy global search across every cached article's title, source, and URL
- Generalized stale-fetch protection into a shared view-ownership guard applied across news, Podcasts, and Sports Scores
- Fixed several Podcasts memory/rendering issues, including a shared image cache being crushed on every fetch and cover art growing past its fixed size
- New app icon, credited to @hyprlab

# v0.8.1a - My Feed Redesign, Memory Fixes & Row Navigation

- Redesigned My Feed as interleaved source/category rows, mirroring Front Page's card layout, with custom RSS feeds able to opt in independently via a new Personalization subpage
- Fixed a memory/freeze regression from that redesign by capping live card widgets per row and tightening HTTP concurrency
- Fixed built-in sources disappearing from My Feed under load, and circular logos being stretched instead of center-cropped
- Fixed Sports' hero carousel staying empty on first load, and My Feed's sidebar unread badge showing inflated counts
- Added a "Go to category" button on Front Page/My Feed rows for quick navigation to the full category page
