# API only: use Citri's own cache, template, tool parser and SSE implementation.
require 'rack'
require 'rackup'
require 'digest'
require 'fileutils'
require 'citri/engine/museglimmer15/rx7900xtx'

class LocalGlimmer < Citri::Engine::MuseGlimmer15::RX7900XTX
  def properties
    super.merge(engine: 'citri', draft: File.basename(@draft), prefill_batch: MuseGlimmer::RING_SLACK,
                kv: {sliding: 'bf16-as-f16', full: 'asymmetric-q4'})
  end

  # The system message, tools and sampling of the last chats whose system
  # message has at least SYSTEM_KEPT tokens, one file for each client (they
  # differ in their tools and in how the message begins). warm reads them into
  # the cache when the engine starts, so that the first question does not wait.
  SYSTEM_DIR = File.expand_path(ENV.fetch('SYSTEM_DIR', '~/.cache/citri/muse-glimmer-1.5-30b'))
  SYSTEM_KEPT = 4096
  SYSTEMS = 2

  def kept_systems = Dir.glob("#{SYSTEM_DIR}/*.json").sort_by { |f| -File.mtime(f).to_f }

  def warm = kept_systems.first(SYSTEMS).each { |file| break if @asked; read_ahead(file) }

  # Reads a kept system message in steps that end in a checkpoint. The slot
  # is free between them, so a question waits for one step at most and goes on
  # from what is already read.
  def read_ahead(file)
    kept = JSON.parse(File.read(file))
    request = Citri::OpenAI::Request.new(chat: true, sampling: kept['sampling'].transform_keys(&:to_sym),
                                         data: kept['data'].merge('messages'=>[*kept['data']['messages'], {'role'=>'user', 'content'=>'.'}]))
    prepared = prepare(request)
    stop = system_end(prepared.ids)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    SYSTEM_KEPT.step(stop + SYSTEM_KEPT - 1, SYSTEM_KEPT) do |n|
      Citri::OpenAI::SLOT.synchronize do
        return if @asked
        @cache.generate(prepared.ids.first([n, stop].min + 1), 0, sampling: prepared.sampling, seed: 0, reuse: true)
      end
    end
    warn format('system message of %d tokens read ahead in %.1f s', stop, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
  rescue StandardError => e
    warn "reading the system message ahead failed: #{e.class}: #{e.message}"
  end

  def call(env)
    path = env['PATH_INFO']
    return super unless %w[/tokenize /apply-template].include?(path)
    return openai_error(405, 'Use POST') unless env['REQUEST_METHOD'] == 'POST'
    data = JSON.parse(env.fetch('rack.input').read)
    raise ArgumentError, 'expected a JSON object' unless data.is_a?(Hash)
    if path == '/tokenize'
      text = data['content']
      raise ArgumentError, 'expected text content' unless text.is_a?(String)
      result = {tokens: Vocab.tokens(@vocab, text, data.fetch('parse_special',true), data.fetch('add_special',false))}
    else
      req = Citri::OpenAI::Request.new(chat: true, data: data, sampling: {})
      prompt = prepare(req).conversation.prompt.b.delete(Chat::OPEN).delete(Chat::CLOSE)
      result = {prompt: prompt.force_encoding('UTF-8')}
    end
    [200, {'content-type'=>'application/json'}, [JSON.generate(result)]]
  rescue ArgumentError, JSON::ParserError => e
    openai_error(400, e.message)
  end

  # Citri upstream accepts only auto/none. Restrict its tool list for a
  # forced choice and require a parsed call rather than returning bare text.
  def prepare(request)
    data = request.data
    # Clients that turn thinking off get the least that the model has.
    if %w[none off minimal].include?(data['reasoning_effort'])
      request = request.dup.tap { |r| r.data = data = data.merge('reasoning_effort'=>'low') }
    end
    choice = data['tool_choice']
    return super unless request.chat && (choice == 'required' || choice.is_a?(Hash))
    tools = data['tools']
    raise ArgumentError, 'tool_choice requires tools' unless tools.is_a?(Array) && !tools.empty?
    if choice.is_a?(Hash)
      name = choice.dig('function','name')
      raise ArgumentError, 'expected a named function' unless choice['type']=='function' && name.is_a?(String)
      tools = tools.select { |t| t.dig('function','name') == name }
      raise ArgumentError, 'unknown tool name' if tools.empty?
    end
    messages = data['messages']
    raise ArgumentError, 'missing messages' unless messages.is_a?(Array) && !messages.empty?
    required = {'role'=>'developer', 'content'=>'You must invoke one of the supplied tools in this turn. Do not answer in prose.'}
    super(request.dup.tap { |r| r.data = data.merge('tools'=>tools, 'tool_choice'=>'auto', 'messages'=>[required,*messages]) })
  end

  def complete(prepared, request, limit, timings, &emit)
    keep_system(prepared, request) if request.chat
    choice = request.data['tool_choice']
    return super unless request.chat && (choice == 'required' || choice.is_a?(Hash))
    result = super(prepared, request, limit, timings) { |field,value| emit.call(field,value) if field == :tool_calls }
    raise ArgumentError, 'model did not complete the required tool call' unless result.first == 'tool_calls'
    result
  end

  private

  # A JSON format is asked for in words after the conversation; the engine has
  # no grammar to enforce it with, so a client still has to check the answer.
  def completion(data, chat, _conversation_id)
    # One user: histories are matched by their text, so that a new conversation
    # goes on from the system message of another one.
    @asked = true
    data = data.except('prompt_cache_key')
    format = data['response_format']
    if chat && format.is_a?(Hash) && %w[json_object json_schema].include?(format['type']) && data['messages'].is_a?(Array)
      schema = format.dig('json_schema', 'schema')
      note = "Answer with one JSON object and nothing else#{", matching this JSON schema: #{JSON.generate(schema)}" if schema}."
      # With the sampling of the chat it belongs to: another one would rebuild
      # the graphs, 10 s for this answer and 10 s for the next question.
      data = (@chat_sampling || {}).merge(data.except('response_format'), 'messages'=>[*data['messages'], {'role'=>'developer', 'content'=>note}])
    elsif chat
      @chat_sampling = data.slice(*Citri::OpenAI::SAMPLE_FIELDS)
    end
    super(data, chat, nil)
  end

  def keep_system(prepared, request)
    return unless (system_end(prepared.ids) || 0) >= SYSTEM_KEPT
    data = request.data.slice('tools', 'tool_choice', 'reasoning_effort', 'chat_template_kwargs')
    data['messages'] = request.data['messages'].first(1).select { |m| %w[system developer].include?(m['role']) }
    text = JSON.generate(data: data, sampling: request.sampling)
    client = Digest::SHA256.hexdigest(JSON.generate([(data['tools'] || []).map { |t| t.dig('function', 'name') }, data['messages'].first&.dig('content').to_s[0, 200]]))[0, 16]
    file = "#{SYSTEM_DIR}/#{client}.json"
    return FileUtils.touch(file) if text == (@kept ||= {})[client] && File.file?(file)
    FileUtils.mkdir_p(SYSTEM_DIR, mode: 0o700)
    File.write("#{file}.new", text, perm: 0o600)
    File.rename("#{file}.new", file)
    @kept[client] = text
    kept_systems.drop(SYSTEMS + 2).each { |old| File.delete(old) }
  rescue SystemCallError => e
    warn "keeping the system message failed: #{e.message}"
  end
end

port = Integer(ENV.fetch('PORT'))
abort 'expected an unprivileged port' unless (1024..65535).cover?(port)
engine = LocalGlimmer.new(model: ARGV.fetch(0), draft: ARGV.fetch(1), vision: false,
                          model_id: 'muse-glimmer-1.5-30b', context_size: 500000,
                          reasoning: 'low', temperature: 0.0, cache_storage: :ram, cache_size: 4096,
                          tolerant_tool_calls: true)   # Muse also writes bash.bash for the tool bash
Thread.new { engine.warm }
begin
  Rackup::Handler::WEBrick.run(engine, Host: '127.0.0.1', Port: port, AccessLog: [], MaxClients: 8) do |server|
    %w[TERM INT].each { |sig| trap(sig) { server.shutdown } }
  end
ensure
  engine.close
end
