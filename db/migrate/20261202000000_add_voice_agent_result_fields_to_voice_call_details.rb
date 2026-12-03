class AddVoiceAgentResultFieldsToVoiceCallDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :voice_call_details, :voice_agent_call_id, :string
    add_column :voice_call_details, :disposition, :string
    add_column :voice_call_details, :reason, :text
    add_column :voice_call_details, :visit_reported_at, :datetime
  end
end
