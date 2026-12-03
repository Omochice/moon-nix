fn main {
  let m : @hashmap.HashMap[Int, Int] = @hashmap.new()
  m.set(1, 2)
  println(m.length())
}
