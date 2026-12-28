# Runs the same alter_table scenarios with whichever lib is on the load path.
require 'sequel'
URL = ENV['KURL'] || 'sqlite:/'
def nd(o={}) Sequel.connect(URL, {:max_connections=>1, :keep_reference=>false}.merge(o)) end
V = nd.sqlite_version
puts "VERSION #{V} #{nd.adapter_scheme}"
S = V >= 33700
def dump(db)
  t = db.fetch("SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY name").all
  t.map{|r| "    #{r[:sql] || r['sql']}"} +
  db.fetch("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name").all.map{|r|
    d = (db.fetch("SELECT * FROM #{db.literal(Sequel.identifier(r[:name]))} LIMIT 5").all rescue ["ERR #{$!.message[0,80]}"])
    "    #{r[:name]}: #{d.inspect}"} +
  ["    fk=#{db.fetch('PRAGMA foreign_keys').single_value} integrity=#{db.fetch('PRAGMA integrity_check').single_value}"]
end
def sc(name, setup, o={}, &blk)
  db = nd(o)
  Array(setup).each{|s| db.run(s)}
  r = begin
    blk.call(db); 'OK'
  rescue Exception => e
    "FAIL #{e.class}: #{e.message.gsub(/\s+/,' ')[0,150]}"
  end
  puts "## #{name}\n    => #{r}"
  puts(begin dump(db) rescue ["    DUMP #{$!.message}"] end)
  db.disconnect
rescue Exception => e
  puts "## #{name}\n    SETUP #{e.class}: #{e.message[0,150]}"
end

KINDS = {'plain'=>''}
KINDS['wr'] = ' WITHOUT ROWID'
KINDS.merge!('strict'=>' STRICT', 'strict+wr'=>' STRICT, WITHOUT ROWID') if S
OPS = {
 'set_column_type integer->text'=>proc{set_column_type :a, :text},
 'set_column_type text->integer (data ok)'=>proc{set_column_type :n, :integer},
 'set_column_type text->integer (data bad)'=>proc{set_column_type :b, :integer},
 'set_column_type String'=>proc{set_column_type :b, String},
 'set_column_type String text'=>proc{set_column_type :b, String, :text=>true},
 'set_column_type Bignum'=>proc{set_column_type :a, :Bignum},
 'set_column_type DateTime'=>proc{set_column_type :b, DateTime},
 'set_column_type pk Integer'=>proc{set_column_type :id, Integer},
 'set_column_default'=>proc{set_column_default :a, 5},
 'set_column_not_null'=>proc{set_column_not_null :a},
 'set_column_allow_null'=>proc{set_column_allow_null :b},
 'add_column unique text'=>proc{add_column :u, :text, :unique=>true},
 'add_column unique String'=>proc{add_column :u, String, :unique=>true},
 'add_column plain String (native)'=>proc{add_column :u, String},
 'add_constraint check'=>proc{add_constraint(:c1){a > 0}},
 'add_unique_constraint'=>proc{add_unique_constraint [:a, :b]},
 'add_foreign_key constraint'=>proc{add_foreign_key [:a], :p},
 'drop_constraint pk'=>proc{drop_constraint :x, :type=>:primary_key},
 'drop_constraint fk'=>proc{drop_constraint :x, :type=>:foreign_key},
 'drop_constraint fk cols'=>proc{drop_foreign_key [:f]},
 'drop_constraint unique'=>proc{drop_constraint :x, :type=>:unique},
 'drop_constraint check'=>proc{drop_constraint :ck},
 'drop_column indexed'=>proc{drop_column :i},
 'drop_column unique'=>proc{drop_column :q},
 'drop_column pk'=>proc{drop_column :id},
 'rename_column'=>proc{rename_column :a, :a2},
 'multi: type+default+unique+drop'=>proc{set_column_type :a, :text; set_column_default :b, 'z'; add_unique_constraint [:a, :b]; drop_column :i},
 'multi: drop pk + add pk'=>proc{drop_constraint :x, :type=>:primary_key; add_primary_key [:id]},
 'multi: drop pk + add composite pk'=>proc{drop_constraint :x, :type=>:primary_key; add_primary_key [:a, :id]},
 'multi: two constraints'=>proc{add_unique_constraint [:a, :b]; add_foreign_key [:a], :p},
 'multi: ok op then String'=>proc{set_column_default :a, 5; set_column_type :b, String},
 'add_primary_key column'=>proc{add_primary_key :id2},
 'set_column_type pk auto_increment'=>proc{set_column_type :id, :integer, :auto_increment=>true},
}
KINDS.each do |k, suf|
  setup = ["CREATE TABLE p(id integer PRIMARY KEY)", "INSERT INTO p VALUES (1)",
    "CREATE TABLE t(id integer PRIMARY KEY, a integer, b text NOT NULL DEFAULT 'x', n text, f integer REFERENCES p(id), i integer, q integer UNIQUE, CONSTRAINT ck CHECK (a < 100))#{suf}",
    "CREATE INDEX t_i ON t(i)", "CREATE UNIQUE INDEX t_an ON t(a, n)",
    "INSERT INTO t VALUES (1, 1, 'abc', '12', 1, 1, 1), (2, 2, 'def', '13', NULL, 2, 2)"]
  OPS.each{|n, op| sc("[#{k}] #{n}", setup){|db| db.alter_table(:t, &op)}}

  comp = ["CREATE TABLE t(a integer, b text, c integer, i integer, PRIMARY KEY (b, a))#{suf}", "CREATE INDEX t_i ON t(i)", "INSERT INTO t VALUES (1, 'x', 3, 4), (2, 'x', 3, 4)"]
  {'set default'=>proc{set_column_default :c, 5}, 'drop pk'=>proc{drop_constraint :x, :type=>:primary_key}, 'drop+new pk'=>proc{drop_constraint :x, :type=>:primary_key; add_primary_key [:a]}, 'drop pk part indexed'=>proc{drop_column :i}, 'add second pk'=>proc{add_primary_key [:c]}, 'set type pk part'=>proc{set_column_type :a, :text}}.each{|n, op| sc("[#{k}] composite: #{n}", comp){|db| db.alter_table(:t, &op)}}
  sc("[#{k}] composite: drop pk column having index", comp + ["CREATE INDEX t_a ON t(a)", "DELETE FROM t WHERE a = 2"]){|db| db.alter_table(:t){drop_column :a}}
  sc("[#{k}] single pk column having index dropped", ["CREATE TABLE t(id integer PRIMARY KEY, a integer)#{suf}", "CREATE INDEX t_id ON t(id)", "INSERT INTO t VALUES (1, 2)"]){|db| db.alter_table(:t){drop_column :id}}
  sc("[#{k}] text pk", ["CREATE TABLE t(id text PRIMARY KEY, a integer)#{suf}", "INSERT INTO t VALUES ('k', 2)"]){|db| db.alter_table(:t){set_column_default :a, 5}}
  sc("[#{k}] generated", ["CREATE TABLE t(id integer PRIMARY KEY, a integer, g integer GENERATED ALWAYS AS (a*2) STORED, h integer AS (a*3))#{suf}", "INSERT INTO t(id, a) VALUES (1, 2)"]){|db| db.alter_table(:t){set_column_default :a, 5}}
  sc("[#{k}] any col", ["CREATE TABLE t(id integer PRIMARY KEY, a any, c integer)#{suf}", "INSERT INTO t VALUES (1, '001', 1)"]){|db| db.alter_table(:t){set_column_default :c, 5}}
  sc("[#{k}] name case differs", ["CREATE TABLE Tab(id integer PRIMARY KEY, c integer)#{suf}"]){|db| db.alter_table(:tab){set_column_default :c, 5}}
  sc("[#{k}] identifier_input upcase", ["CREATE TABLE T(ID integer PRIMARY KEY, C integer)#{suf}"]){|db| db.identifier_input_method = :upcase; db.identifier_output_method = :downcase; db.alter_table(:t){set_column_default :c, 5}}
  sc("[#{k}] identifier_input reverse", ["CREATE TABLE cba(di integer PRIMARY KEY, c integer)#{suf}"]){|db| db.extension :identifier_mangling rescue nil; db.identifier_input_method = :reverse; db.identifier_output_method = :reverse; db.alter_table(:abc){set_column_default :c, 5}; db.identifier_input_method = db.identifier_output_method = nil}
  sc("[#{k}] odd name", ["CREATE TABLE \"a'b c\"(id integer PRIMARY KEY, c integer)#{suf}"]){|db| db.alter_table(:"a'b c"){set_column_default :c, 5}}
  sc("[#{k}] string name", ["CREATE TABLE t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| db.alter_table('t'){set_column_default :c, 5}}
  sc("[#{k}] Identifier", ["CREATE TABLE t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| db.alter_table(Sequel.identifier(:t)){set_column_default :c, 5}}
  sc("[#{k}] qualified main", ["CREATE TABLE t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| db.alter_table(Sequel[:main][:t]){set_column_default :c, 5}}
  att = "ATTACH ':memory:' AS att"
  sc("[#{k}] attached only, unqualified", [att, "CREATE TABLE att.t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| begin db.alter_table(:t){set_column_default :c, 5} ensure puts "    att: #{db[Sequel[:att][:sqlite_master]].select_map(:sql).inspect}" end}
  sc("[#{k}] attached qualified", [att, "CREATE TABLE att.t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| begin db.alter_table(Sequel[:att][:t]){set_column_default :c, 5} ensure puts "    att: #{db[Sequel[:att][:sqlite_master]].select_map(:sql).inspect}" end}
  other = suf.empty? ? (S ? ' STRICT' : ' WITHOUT ROWID') : ''
  sc("[#{k}] main + attached same name other kind", [att, "CREATE TABLE att.t(id integer PRIMARY KEY, c integer)#{other}", "CREATE TABLE t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| begin db.alter_table(:t){set_column_default :c, 5} ensure puts "    att: #{db[Sequel[:att][:sqlite_master]].select_map(:sql).inspect}" end}
  sc("[#{k}] temp shadows main other kind", ["CREATE TABLE t(id integer PRIMARY KEY, c integer)#{other}", "CREATE TEMP TABLE t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| begin db.alter_table(:t){set_column_default :c, 5} ensure puts "    temp: #{db[:sqlite_temp_master].select_map(:sql).inspect}" end}
  sc("[#{k}] temp only", ["CREATE TEMP TABLE t(id integer PRIMARY KEY, c integer)#{suf}"]){|db| begin db.alter_table(:t){set_column_default :c, 5} ensure puts "    temp: #{db[:sqlite_temp_master].select_map(:sql).inspect}" end}
  sc("[#{k}] broken view present", ["CREATE TABLE t(id integer PRIMARY KEY, c integer)#{suf}", "CREATE VIEW v AS SELECT * FROM nonexist"]){|db| db.alter_table(:t){set_column_default :c, 5}}
  sc("[#{k}] rescued inside outer transaction", ["CREATE TABLE t(id integer PRIMARY KEY, b text)#{suf}", "INSERT INTO t VALUES (1, 'x')"]){|db| db.transaction{begin db.alter_table(:t){set_column_type :b, String} rescue puts "    rescued #{$!.class}" end}}
  sc("[#{k}] outer transaction, not rescued", ["CREATE TABLE t(id integer PRIMARY KEY, b text)#{suf}", "INSERT INTO t VALUES (1, 'x')"]){|db| db.transaction{db.alter_table(:t){set_column_type :b, String}}}
  sc("[#{k}] foreign_keys off", ["CREATE TABLE t(id integer PRIMARY KEY, b text)#{suf}", "INSERT INTO t VALUES (1, 'x')"], :foreign_keys=>false){|db| db.alter_table(:t){set_column_type :b, String}}
end
sc("[plain] existing failure rescued inside outer transaction", ["CREATE TABLE t(id integer PRIMARY KEY, b text)", "INSERT INTO t VALUES (1, 'x'), (2, 'x')"]){|db| db.transaction{begin db.alter_table(:t){add_unique_constraint [:b]} rescue puts "    rescued #{$!.class}" end}}
sc("missing table", []){|db| db.alter_table(:nope){set_column_default :c, 5}}
if S
  sc("create_table strict String", []){|db| db.create_table(:t, :strict=>true){String :a}}
  sc("log of queries", ["CREATE TABLE t(id integer PRIMARY KEY, c integer) STRICT"]){|db| require 'logger'; l = Logger.new($stdout); l.formatter = proc{|_,_,_,m| "    LOG #{m.sub(/\(\d.*?s\) /,'')}\n"}; db.loggers << l; db.alter_table(:t){set_column_default :c, 5}; db.loggers.clear}
end
# mock databases reporting a new SQLite version
[30903, 34000, 35500].each do |v|
  m = Sequel.mock(:host=>'sqlite'); m.instance_variable_set(:@sqlite_version, v)
  m.fetch = proc{|q| q =~ /table_x?info/ ? {:name=>'c', :type=>'integer', :pk=>0, :hidden=>0, :notnull=>0} : (raise('none') if q =~ /_backup0/; [])}
  r = (m.alter_table(:t){set_column_default :c, 5}; 'OK') rescue "FAIL #{$!.class} #{$!.message}"
  puts "## mock #{v} #{r}", m.sqls.map{|s| "    #{s}"}
end
