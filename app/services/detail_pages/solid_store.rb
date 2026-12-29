# frozen_string_literal: true

module DetailPages
  # One disposable SQLite database per installation. Dokku can boot multiple
  # containers against a new volume at once, including during a rolling deploy.
  module SolidStore
    # @param directory [Pathname] Shared local directory outside Rails FileStore.
    # @return [SolidCache::Store] Size-limited cache with write-driven expiry.
    def self.build(directory)
      File.open(directory.join('setup.lock'), 'a') do |lock|
        lock.flock(File::LOCK_EX)
        SolidCache::Record.with_connection do |db|
          raise 'Detail HTML requires SQLite' unless db.adapter_name == 'SQLite'
          raise 'Detail HTML requires WAL' unless db.select_value('PRAGMA journal_mode') == 'wal'

          create_table(db) unless db.table_exists?(:solid_cache_entries)
        end
      end
      SolidCache::Store.new(max_size: 3.gigabytes, max_age: 1.week.to_i, expiry_method: :thread).tap(&:setup!)
    end

    # Solid Cache 1.x schema. Never load a destructive schema dump on boot or
    # register this disposable file with the application's PostgreSQL migrations.
    def self.create_table(db)
      db.transaction do
        db.create_table :solid_cache_entries do |t|
          t.binary :key, limit: 1024, null: false
          t.binary :value, limit: 536_870_912, null: false
          t.datetime :created_at, null: false
          t.integer :key_hash, limit: 8, null: false
          t.integer :byte_size, null: false
          t.index :byte_size
          t.index %i[key_hash byte_size]
          t.index :key_hash, unique: true
        end
      end
    end
    private_class_method :create_table
  end
end
