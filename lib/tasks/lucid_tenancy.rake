namespace :lucid do
  namespace :tenancy do
    desc "Migrates the shared schema, the template and every tenant"
    task migrate: "db:load_config" do
      Lucid::Tenancy::Migrator.migrate
      Lucid::Tenancy.dump_schemas if ActiveRecord.dump_schema_after_migration
    end

    desc "Rolls back STEP migrations (default 1), or every migration newer than VERSION, in every schema"
    task rollback: "db:load_config" do
      if ENV["VERSION"]
        abort "VERSION must be a number" unless ENV["VERSION"].match?(/\A\d+\z/)

        Lucid::Tenancy::Migrator.rollback(to: ENV["VERSION"].to_i)
      else
        Lucid::Tenancy::Migrator.rollback(steps: ENV.fetch("STEP", 1).to_i)
      end
      Lucid::Tenancy.dump_schemas if ActiveRecord.dump_schema_after_migration
    end

    desc "Lists pending migrations per schema"
    task status: "db:load_config" do
      Lucid::Tenancy::Migrator.pending.each { |schema, versions| puts "#{schema}: #{versions.empty? ? 'up to date' : versions.join(', ')}" }
    end

    desc "Creates the version table of a tenant schema that has none, marked in sync with the template"
    task :baseline, [:identifier] => "db:load_config" do |_task, args|
      tenants = args[:identifier] ? [Lucid::Tenancy.send(:resolve, args[:identifier])] : Lucid::Tenancy.tenants.order(Lucid::Tenancy.tenant_class.primary_key).to_a
      tenants.each { |tenant| puts "baseline: #{Lucid::Tenancy.baseline(tenant)}" }
    end

    desc "Writes the tenant schema dump (config.tenant_schema_path) from the template schema"
    task dump: "db:load_config" do
      Lucid::Tenancy::SchemaDump.write if Lucid::Tenancy::Template.exists?
    end

    desc "Fails when the tenant schema dump (config.tenant_schema_path) is out of sync with the template schema"
    task check: "db:load_config" do
      abort "#{Lucid::Tenancy.configuration.tenant_schema_path} is out of date, run lucid:tenancy:dump" unless Lucid::Tenancy::SchemaDump.in_sync?
    end
  end
end

%w[db:migrate db:rollback db:migrate:status db:migrate:up db:migrate:down db:migrate:redo].each do |name|
  Rake::Task[name].clear if Rake::Task.task_defined?(name)
end

namespace :db do
  namespace :migrate do
    desc "Lists pending migrations per schema"
    task status: "db:load_config" do
      Rake::Task["lucid:tenancy:status"].invoke
    end

    %w[up down redo].each do |name|
      desc "Not supported by lucid-tenancy: use db:migrate and db:rollback"
      task name => "db:load_config" do
        abort "db:migrate:#{name} runs in the shared schema only; use db:migrate or db:rollback STEP=n with lucid-tenancy"
      end
    end
  end
end

namespace :db do
  desc "Migrates the shared schema, the template and every tenant"
  task migrate: "db:load_config" do
    Rake::Task["lucid:tenancy:migrate"].invoke
  end

  desc "Rolls back the last migration (STEP=n) or everything newer than VERSION in every schema"
  task rollback: "db:load_config" do
    Rake::Task["lucid:tenancy:rollback"].invoke
  end

  task :prepare do
    Lucid::Tenancy::Migrator.migrate
    Rake::Task["lucid:tenancy:dump"].invoke
  end
end
