# frozen_string_literal: true

require 'tempfile'
require 'tmpdir'

# Nightly maintenance for the shared Rails FileStore. Only Rails can decide
# expiry from the serialized entry. A generation change does not touch the file.
class FileStoreCleanup
  LIMIT = 3.gigabytes
  TARGET = 5.gigabytes / 2
  DETAIL_PATH = %r{/(?:census|people|buildings)-public-detail%2F}

  # @param store [ActiveSupport::Cache::FileStore] The installation's Rails cache.
  def initialize(store)
    @store = store
    @root = File.expand_path(store.cache_path)
  end

  # @return [Integer] Number of additional entries evicted after normal expiration.
  def call
    @store.cleanup
    return 0 unless over_limit?

    Tempfile.create('filestore-eviction') do |index|
      bytes = index_entries(index)
      return 0 if bytes <= LIMIT

      Dir.mktmpdir('.eviction-', @root) do |directory|
        trim(index, bytes, File.join(directory, 'candidate'))
      end
    end
  end

  private

  def over_limit?
    bytes = 0
    walk(@root) do |_path, stat|
      bytes += allocated(stat)
      return true if bytes > LIMIT
    end
    false
  end

  # Do not follow symlinks or include atomic writes and keep files in the
  # store root. Rails shards entries into hexadecimal directories and splits
  # long encoded keys into further path components.
  def walk(directory, &block)
    Dir.each_child(directory) do |name|
      next if directory == @root && !name.match?(/\A[0-9A-F]{3}\z/)

      path = File.join(directory, name)
      stat = File.lstat(path)
      if stat.directory?
        yield path, stat
        walk(path, &block)
      elsif stat.file? && directory != @root
        yield path, stat
      end
    rescue Errno::ENOENT
      # Another request removed this entry or its empty parent.
      next
    end
  rescue Errno::ENOENT
    # A new FileStore has no root until its first write.
    raise unless directory == @root
  end

  # stat(2) reports allocated blocks in 512-byte units on Linux and macOS.
  def allocated(stat)
    stat.blocks * 512
  end

  def timestamp(stat)
    format('%d.%09d', stat.mtime.to_i, stat.mtime.nsec)
  end

  # Only overflow runs need a sorted snapshot. Allow sort to spill to disk
  # instead of retaining hundreds of thousands of path strings in Rails.
  def index_entries(index)
    cutoff = Time.now
    generations = DetailPages::GenerationSnapshot.load
    bytes = 0
    IO.popen({ 'LC_ALL' => 'C' }, %w[sort -S 16M -k1,1n -k2,2n], 'w', out: index) do |sort|
      walk(@root) do |path, stat|
        bytes += allocated(stat)
        # New writes can have perfectly valid tokens absent from the snapshot.
        next unless stat.file? && stat.mtime < cutoff

        priority = invalidated?(path, generations) ? 0 : 1
        sort.puts "#{priority} #{timestamp(stat)} #{stat.ino} #{allocated(stat)} #{path.dump}"
      end
    end
    raise "FileStore sort failed: #{$?}" unless $?.success?

    index.rewind
    bytes
  end

  # Use the configured Rails decoder, leaving compressed HTML unexpanded.
  # FileStore's public read returns only the value, discarding its version.
  def invalidated?(path, generations)
    return false unless DETAIL_PATH.match?(path)

    entry = @store.send(:deserialize_entry, File.binread(path))
    entry.is_a?(ActiveSupport::Cache::Entry) && generations.invalidated?(entry.version)
  end

  def trim(index, bytes, candidate)
    remaining = bytes
    evicted = invalidated = 0
    index.each_line do |line|
      break if remaining <= TARGET

      priority, time, inode, size, encoded = line.chomp.split(' ', 5)
      path = encoded.undump
      stat = File.lstat(path)
      remaining += allocated(stat) - Integer(size)
      next unless stat.file? && stat.ino == Integer(inode) && timestamp(stat) == time

      next unless evict(path, candidate, stat)

      invalidated += 1 if priority == '0'
      evicted += 1
      remaining -= allocated(stat) + prune(File.dirname(path))
    rescue Errno::ENOENT
      remaining -= Integer(size)
    end
    Rails.logger.info("FileStore cleanup after_expiry_bytes=#{bytes} evicted=#{evicted} " \
                      "invalidated=#{invalidated} estimated_bytes=#{remaining}")
    evicted
  end

  # Rails replaces files by atomic rename. Claim the actual inode before
  # deleting it, closing the race between the final stat and unlink. If a
  # writer won, put its file back unless a newer write is already in place.
  def evict(path, candidate, expected)
    File.rename(path, candidate)
    actual = File.lstat(candidate)
    if actual.ino != expected.ino || actual.mtime != expected.mtime
      restore(candidate, path)
      return false
    end

    File.unlink(candidate)
    true
  end

  def restore(candidate, path)
    File.link(candidate, path)
  rescue Errno::EEXIST
    # A second concurrent write already owns this key.
  ensure
    File.unlink(candidate)
  end

  def prune(directory)
    freed = 0
    until directory == @root
      stat = File.lstat(directory)
      Dir.rmdir(directory)
      freed += allocated(stat)
      directory = File.dirname(directory)
    end
    freed
  rescue Errno::ENOTEMPTY, Errno::ENOENT
    freed
  end
end
