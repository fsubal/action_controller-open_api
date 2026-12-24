namespace :redoc do
  desc "Update the Redoc that the document page loads, with its hash, to the newest release of its major version"
  task :update do
    require_relative "redoc_update"

    root = File.expand_path("..", __dir__)
    from = RedocUpdate.current_version(root)
    to = RedocUpdate.newest_version(RedocUpdate.fetch_metadata, from)

    if to == from
      puts "Redoc #{from} is up to date"
    else
      RedocUpdate.write(root, from: from, to: to, integrity: RedocUpdate.fetch_integrity(to))
      puts "Updated Redoc from #{from} to #{to}"
    end
  end
end
