# frozen_string_literal: true

namespace :eseq_flowcell do
  desc 'Rebroadcast eseq_flowcell messages with the goal to repopulate the eseq_flowcell table with the loading_concentration values'
  task rebroadcast_eseq_flowcell_messages: :environment do
    pipeline = Pipeline.find_by!(name: 'Element Aviti')
    batches = Batch.where(pipeline_id: pipeline.id)
    puts "Found #{batches.count} Element Aviti batches to rebroadcast"

    failed = []
    batches.find_each do |batch|
      batch.rebroadcast
    rescue StandardError => e
      failed << batch.id
      puts "Failed to rebroadcast batch #{batch.id}: #{e.message}"
    end

    if failed.empty?
      puts 'All batches rebroadcasted successfully'
    else
      puts "Completed with #{failed.size} failures: #{failed.join(', ')}"
    end
  end
end